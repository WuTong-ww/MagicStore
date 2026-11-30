"""Selection must not silently lose targets or trust an incomplete git diff."""
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
import suite_catalog as suites


class SelectionTests(unittest.TestCase):
    def setUp(self):
        area = ROOT/'.tools/test-speed/fixtures'
        area.mkdir(parents=True, exist_ok=True)
        self.tmp = tempfile.TemporaryDirectory(dir=area)
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        for name in ['tests/suites', 'tests/ui', 'tests/save', 'tests/people']:
            (self.root/name).mkdir(parents=True)
        for name in ['tests/ui/a.gd', 'tests/save/restart.gd', 'tests/people/test_a.py']:
            (self.root/name).touch()
        (self.root/'tests/suites/base.txt').write_text(
            '# serial: tests/save/restart.gd\n'
            'tests/ui/a.gd\nshared|tests/save/restart.gd|write\n'
            'shared|tests/save/restart.gd|read\nunittest|tests/people\n')
        (self.root/'tests/suites/r4_ui.txt').write_text('tests/ui/a.gd\n')
        (self.root/'tests/suites/r4_art.txt').write_text('shared|tests/people/test_a.py\n')
        self.config = {'version': 1, 'smoke': ['tests/ui/a.gd'], 'rules': [
            {'paths': ['scripts/ui/**'], 'suites': ['r4_ui.txt'], 'targets': []},
            {'paths': ['scripts/save/**'], 'suites': [], 'targets': ['tests/save/**']}]}

    def test_manifest_preserves_write_read_and_discovery_deduplication(self):
        targets = suites.load_targets(self.root)
        self.assertEqual([t.key for t in targets], ['tests/ui/a.gd', 'tests/save/restart.gd|write',
                         'tests/save/restart.gd|read', 'tests/people'])
        self.assertTrue(targets[1].serial)
        self.assertEqual(targets[1].serial, targets[2].serial)
        self.assertIn('r4_ui.txt', targets[0].suites)
        self.assertIn('r4_art.txt', targets[3].suites)

    def test_ui_selection_is_union_with_smoke(self):
        chosen, level, reasons = suites.select_targets(suites.load_targets(self.root), self.config,
                                                       ['scripts/ui/a.gd'], 'quick')
        self.assertEqual(level, 'quick')
        self.assertEqual([t.key for t in chosen], ['tests/ui/a.gd'])

    def test_unmatched_deleted_path_falls_back_to_all_headless(self):
        chosen, level, reasons = suites.select_targets(suites.load_targets(self.root), self.config,
                                                       ['unknown/deleted.gd'], 'quick')
        self.assertEqual(level, 'standard')
        self.assertEqual(len(chosen), 4)
        self.assertIn('unknown/deleted.gd', ' '.join(reasons))

    def test_changed_registered_test_selects_its_discovery_target(self):
        chosen, level, _ = suites.select_targets(suites.load_targets(self.root), self.config,
                                                 ['tests/people/test_a.py'], 'quick')
        self.assertEqual(level, 'quick')
        self.assertEqual([t.key for t in chosen], ['tests/ui/a.gd', 'tests/people'])

    def test_save_selection_includes_both_restart_phases(self):
        chosen, _, _ = suites.select_targets(suites.load_targets(self.root), self.config,
                                             ['scripts/save/service.gd'], 'quick')
        self.assertEqual([t.key for t in chosen], ['tests/ui/a.gd', 'tests/save/restart.gd|write',
                         'tests/save/restart.gd|read'])

    def test_map_rejects_unsafe_unknown_empty_or_invalid_fields(self):
        suites.validate_map(self.config, self.root, suites.load_targets(self.root))
        for change in [{'version': True}, {'rules': []}, {'smoke': ['../escape']},
                       {'extra': []}, {'rules': [{'paths': ['x/**'], 'suites': ['missing.txt'], 'targets': []}]}]:
            bad = {**self.config, **change}
            with self.subTest(change=change), self.assertRaises(ValueError):
                suites.validate_map(bad, self.root, suites.load_targets(self.root))

    def test_missing_test_or_bad_serial_metadata_is_an_error(self):
        manifest = self.root/'tests/suites/bad.txt'
        for text in ['../escape.gd\n', 'tests/ui/missing.gd\n', '# serial: absent*\ntests/ui/a.gd\n']:
            manifest.write_text(text)
            with self.subTest(text=text), self.assertRaises(ValueError):
                suites.load_targets(self.root)

    def test_git_includes_committed_staged_unstaged_untracked_and_deleted_names(self):
        def git(*args):
            return subprocess.check_output(['git', *args], cwd=self.root, stderr=subprocess.STDOUT)
        git('init', '-q'); git('config', 'user.email', 'fixture@example.invalid')
        git('config', 'user.name', 'Fixture')
        for name in ['committed.txt', 'staged.txt', 'working.txt', 'deleted.txt', 'netzero.txt']:
            (self.root/name).write_text('base')
        git('add', '.'); git('commit', '-qm', 'base')
        git('update-ref', 'refs/remotes/origin/codex/round4', 'HEAD')
        (self.root/'committed.txt').write_text('commit'); git('add', 'committed.txt')
        git('commit', '-qm', 'change')
        (self.root/'staged.txt').write_text('stage'); git('add', 'staged.txt')
        (self.root/'working.txt').write_text('work'); (self.root/'deleted.txt').unlink()
        (self.root/'netzero.txt').write_text('stage'); git('add', 'netzero.txt')
        (self.root/'netzero.txt').write_text('base')
        (self.root/'空 格.txt').write_text('new')
        self.assertEqual(set(suites.changed_files(self.root)),
                         {'committed.txt', 'staged.txt', 'working.txt', 'deleted.txt', 'netzero.txt', '空 格.txt'})

    def test_git_failure_is_not_an_empty_diff(self):
        subprocess.check_call(['git', 'init', '-q'], cwd=self.root)
        with self.assertRaises(RuntimeError):
            suites.changed_files(self.root)

    def test_import_selection_handles_assets_settings_and_missing_cache(self):
        self.assertFalse(suites.needs_import(['scripts/ui/a.gd'], cache_ready=True))
        for paths, ready in [(['assets/new.png'], True), (['assets/deleted.png.import'], True),
                             (['project.godot'], True), (['export_presets.cfg'], True), ([], False)]:
            self.assertTrue(suites.needs_import(paths, cache_ready=ready))

    def test_single_star_does_not_cross_directories_but_double_star_does(self):
        self.assertFalse(suites.path_matches('tests/runner/user_dir_probe.gd', 'tests/*.gd'))
        self.assertTrue(suites.path_matches('scripts/ui/nested/a.gd', 'scripts/ui/**'))
        self.assertTrue(suites.path_matches('tests/ui/a.gd', 'tests/ui/*.gd'))


if __name__ == '__main__':
    unittest.main()
