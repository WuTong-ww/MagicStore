"""Real child processes prove isolation, scheduling and failure propagation."""
import json
import os
import sys
import tempfile
import unittest
import subprocess
import time
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT/'tools'))
import suite_runner as runner
from suite_catalog import Target


class RunnerTests(unittest.TestCase):
    def setUp(self):
        area = ROOT/'.tools/test-speed/fixtures'
        area.mkdir(parents=True, exist_ok=True)
        self.tmp = tempfile.TemporaryDirectory(dir=area)
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        (self.root/'tests').mkdir()
        self.script = self.root/'tests/child.py'
        self.script.write_text('''import json, os, sys, time
from pathlib import Path
p=Path(os.environ['MAGIC_TEST_DATA']); p.mkdir(parents=True,exist_ok=True)
start=time.time(); time.sleep(0.15)
if sys.argv[1]=='write': (p/'marker').write_text('saved')
if sys.argv[1]=='read': assert (p/'marker').read_text()=='saved'
if sys.argv[1]=='uidfail' and not Path('uid-repaired').exists():
 Path('uid-repaired').touch(); print('WARNING: invalid UID: uid://fixture',flush=True); sys.exit(2)
print(json.dumps({'start':start,'end':time.time(),'data':str(p),'temp':os.environ['TMP']}))
if sys.argv[1]=='warn': print('WARNING: invalid UID: uid://fixture - using text path instead',flush=True)
if sys.argv[1]=='bad': sys.exit(7)
''')

    def target(self, arg, serial=''):
        return Target('tests/child.py', (arg,), '', ('base.txt',), 'headless', serial)

    def run_targets(self, targets, fail_fast=False):
        area = self.root/f'run-{len(list(self.root.glob("run-*")))}'
        area.mkdir()
        return runner.run_targets(targets, self.root, area, 'unused-engine', jobs=2, fail_fast=fail_fast)

    def details(self, row):
        return json.loads(Path(row['log']).read_text().strip())

    def test_parallel_children_have_distinct_data_and_temp_and_overlap(self):
        rows = self.run_targets([self.target('one'), self.target('two')])
        self.assertEqual([r['exit_code'] for r in rows], [0, 0])
        a, b = map(self.details, rows)
        self.assertNotEqual(a['data'], b['data']); self.assertNotEqual(a['temp'], b['temp'])
        self.assertLess(max(a['start'], b['start']), min(a['end'], b['end']))

    def test_serial_restart_phases_share_state_and_form_a_barrier(self):
        rows = self.run_targets([self.target('one'), self.target('two'),
                                 self.target('write', 'restart'), self.target('read', 'restart'),
                                 self.target('after')])
        self.assertTrue(all(r['passed'] for r in rows))
        a, b, write, read, after = map(self.details, rows)
        self.assertLessEqual(max(a['end'], b['end']), write['start'])
        self.assertLessEqual(write['end'], read['start'])
        self.assertLessEqual(read['end'], after['start'])
        self.assertEqual(write['data'], read['data'])
        self.assertNotEqual(after['data'], read['data'])

    def test_quick_fail_fast_never_starts_later_target(self):
        rows = self.run_targets([self.target('bad'), self.target('later')], fail_fast=True)
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]['exit_code'], 7)
        self.assertFalse(rows[0]['passed'])

    def test_standard_collects_all_failures(self):
        rows = self.run_targets([self.target('bad'), self.target('ok'), self.target('bad', 'serial')])
        self.assertEqual(len(rows), 3)
        self.assertEqual(sum(not row['passed'] for row in rows), 2)

    def test_godot_errors_and_uid_warning_are_detected(self):
        self.assertFalse(runner.output_passes(0, 'SCRIPT ERROR: broken', godot=True))
        self.assertFalse(runner.output_passes(0, 'ERROR: broken', godot=True))
        self.assertFalse(runner.output_passes(1, 'all checks passed', godot=True))
        self.assertTrue(runner.uid_warning('WARNING: ext_resource, invalid UID: uid://x - using text path instead'))
        self.assertFalse(runner.uid_warning('WARNING: test fixture expects a missing file'))

    def test_jobs_are_capped_to_cpu_minus_one_with_single_core_floor(self):
        self.assertEqual(runner.effective_jobs(4, 16), 4)
        self.assertEqual(runner.effective_jobs(4, 4), 3)
        self.assertEqual(runner.effective_jobs(9, 1), 1)
        with self.assertRaises(ValueError): runner.effective_jobs(0, 16)

    def test_real_godot_user_directory_isolation(self):
        engine = runner.find_engine(ROOT)
        area = self.root/'godot-proof'
        area.mkdir()
        def probe(scope):
            import subprocess
            env = runner.isolated_environment(area, scope, engine)
            env['MAGIC_TEST_SCOPE'] = scope
            result = subprocess.run([str(engine), '--headless', '--path', str(ROOT), '--script',
                                     'res://tests/runner/user_dir_probe.gd'], env=env,
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                                    encoding='utf-8', errors='replace')
            self.assertEqual(result.returncode, 0, result.stdout)
            return json.loads(next(line for line in result.stdout.splitlines() if line.startswith('{')))
        with ThreadPoolExecutor(max_workers=2) as pool:
            a, b = list(pool.map(probe, ['worker-a', 'worker-b']))
        self.assertNotEqual(a['user_dir'], b['user_dir'])
        self.assertEqual(a['saved'], 'worker-a')
        self.assertEqual(b['saved'], 'worker-b')

    def test_uid_retry_uses_fresh_title_fixture_and_preserves_initial_native_log(self):
        target = Target('tests/title.gd', ('--seed', '{run}', '--save-dir={saves}/x'), 'title:seed', (), 'headless', 'title:*')
        first = runner.command_for(target, self.root, self.root/'test_run', 'engine', attempt=1)
        retry = runner.command_for(target, self.root, self.root/'test_run', 'engine', attempt=2)
        self.assertNotEqual(first[first.index('--log-file')+1], retry[retry.index('--log-file')+1])
        self.assertEqual(first[-2], 'test_run')
        self.assertEqual(retry[-2], 'test_run_retry2')
        self.assertTrue(retry[-1].endswith('test_run_retry2/x'))

    def test_godot_error_terminates_child_without_waiting_for_quit(self):
        script = self.root/'tests/broken.py'
        script.write_text("import time\nprint('SCRIPT ERROR: Parse Error: deliberately broken fixture',flush=True)\ntime.sleep(30)\n")
        start = time.perf_counter()
        code, output = runner.run_process([sys.executable, '-B', str(script)], self.root, os.environ.copy(), godot=True)
        self.assertFalse(runner.output_passes(code, output, godot=True))
        self.assertIn('deliberately broken fixture', output)
        self.assertLess(time.perf_counter()-start, 5)

    def test_uid_warning_before_unrelated_failure_does_not_resume_quick(self):
        area = self.root/'uid-quick'; area.mkdir()
        imports = []
        rows, initial = runner.execute_with_recovery(
            [self.target('warn'), self.target('bad'), self.target('later')], self.root, area,
            'unused-engine', jobs=2, fail_fast=True, refresh=lambda: imports.append('import'))
        self.assertEqual(len(imports), 1)
        self.assertEqual([r['target'] for r in rows], ['tests/child.py|warn', 'tests/child.py|bad'])
        self.assertFalse(rows[-1]['passed'])
        self.assertEqual(rows[-1]['attempt'], 1)

    def test_uid_recovery_runs_pending_serial_member_only_once(self):
        area = self.root/'uid-serial'; area.mkdir()
        imports = []
        rows, initial = runner.execute_with_recovery(
            [self.target('uidfail', 'restart-uid'), self.target('ok', 'restart-uid')], self.root, area,
            'unused-engine', jobs=2, fail_fast=True, refresh=lambda: imports.append('import'))
        self.assertTrue(all(r['passed'] for r in rows))
        self.assertEqual(len(imports), 1)
        self.assertEqual(len(initial), 1)
        self.assertEqual([r['target'] for r in rows], ['tests/child.py|uidfail', 'tests/child.py|ok'])
        self.assertEqual(len(list((area/'logs').glob('*.log'))), 3)

    def init_git(self):
        for args in [('init', '-q'), ('config', 'user.email', 'fixture@example.invalid'),
                     ('config', 'user.name', 'Fixture'), ('add', '.'), ('commit', '-qm', 'fixture')]:
            subprocess.check_call(['git', *args], cwd=self.root, stdout=subprocess.DEVNULL)

    def test_import_fingerprint_tracks_settings_outside_assets(self):
        (self.root/'assets').mkdir()
        (self.root/'docs').mkdir()
        settings = self.root/'docs/example.csv.import'; settings.write_text('original')
        self.init_git()
        before = runner.import_fingerprint(self.root)
        settings.write_text('changed')
        self.assertNotEqual(before, runner.import_fingerprint(self.root))

    def test_cache_requires_actual_imported_payload(self):
        (self.root/'assets').mkdir()
        (self.root/'assets/font.ttf').write_bytes(b'fixture font')
        (self.root/'assets/font.ttf.import').write_text('[deps]\ndest_files=["res://.godot/imported/font.fontdata"]\n')
        (self.root/'.godot/imported').mkdir(parents=True)
        for name in ['uid_cache.bin', 'global_script_class_cache.cfg']:
            (self.root/'.godot'/name).write_text('cache marker')
        self.init_git()
        self.assertFalse(runner.cache_ready(self.root))
        (self.root/'.godot/imported/font.fontdata').write_bytes(b'payload')
        self.assertTrue(runner.cache_ready(self.root))

    def test_failed_engine_setup_writes_failed_receipt_and_csv(self):
        (self.root/'tests/suites').mkdir()
        (self.root/'tests/suites/base.txt').write_text('shared|tests/child.py|ok\n')
        (self.root/'tests/suites/map.json').write_text(json.dumps({'version': 1, 'smoke': ['tests/child.py'],
            'rules': [{'paths': ['**'], 'suites': [], 'targets': []}]}))
        (self.root/'scripts/dev').mkdir(parents=True)
        (self.root/'scripts/dev/toolchain.json').write_text(json.dumps({'version':'missing', 'version_output':'missing'}))
        self.init_git()
        result = runner.main(['--level', 'standard'], root=self.root)
        self.assertEqual(result, 1)
        latest = json.loads((self.root/'.tools/test-runs/latest-standard.json').read_text())
        summary = Path(latest['summary'])
        receipt = json.loads(summary.read_text(encoding='utf-8'))
        self.assertIn('infrastructure_error', receipt)
        self.assertEqual(receipt['exit_code'], 1)
        self.assertTrue((summary.parent/'timings.csv').is_file())

    def test_unittest_fixture_output_does_not_trigger_project_uid_reimport(self):
        folder = self.root/'tests/discovery'; folder.mkdir()
        (folder/'test_warning.py').write_text("import unittest\nclass Fixture(unittest.TestCase):\n def test_warning(self): print('WARNING: invalid UID: uid://test-fixture')\n")
        rows = self.run_targets([Target('tests/discovery', (), 'unittest')])
        self.assertTrue(rows[0]['passed'])
        self.assertFalse(rows[0]['uid_warning'])

    def test_error_terminates_owned_console_child_tree(self):
        script = self.root/'tests/console_parent.py'
        script.write_text("import subprocess,sys\nsubprocess.run([sys.executable,'-c',\"import time; print('SCRIPT ERROR: child fixture',flush=True); time.sleep(5)\"])\n")
        start = time.perf_counter()
        code, output = runner.run_process([sys.executable, '-B', str(script)], self.root, os.environ.copy(), godot=True)
        self.assertIn('child fixture', output)
        self.assertFalse(runner.output_passes(code, output, godot=True))
        self.assertLess(time.perf_counter()-start, 2.5)


if __name__ == '__main__':
    unittest.main()
