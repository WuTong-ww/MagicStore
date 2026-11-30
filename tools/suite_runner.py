"""Tiered regression runner; independent child environments, serial barriers and receipts."""
import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import csv
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import shutil
import subprocess
import sys
import time
import uuid

from suite_catalog import changed_files, load_targets, needs_import, select_targets, validate_map

ROOT = Path(__file__).resolve().parents[1]


def effective_jobs(requested, cpus=None):
    if requested < 1:
        raise ValueError('Jobs must be positive')
    return min(requested, max(1, (cpus or os.cpu_count() or 1)-1))


def output_passes(code, output, godot=False):
    return code == 0 and (not godot or re.search(r'SCRIPT ERROR:|ERROR:', output) is None)


def uid_warning(output):
    return bool(re.search(r'invalid UID|UID.*(?:cache|not found|missing)|(?:cache|missing).*UID', output, re.I))


def isolated_environment(area, scope, engine):
    env = os.environ.copy()
    base = Path(area)/'data'/hashlib.sha256(scope.encode()).hexdigest()[:20]
    for key, folder in {'APPDATA': 'appdata', 'LOCALAPPDATA': 'localappdata',
                        'XDG_DATA_HOME': 'xdg-data', 'XDG_CACHE_HOME': 'xdg-cache',
                        'XDG_CONFIG_HOME': 'xdg-config', 'TEMP': 'temp', 'TMP': 'temp',
                        'TMPDIR': 'temp', 'MAGIC_TEST_DATA': 'fixture'}.items():
        destination = base/folder
        destination.mkdir(parents=True, exist_ok=True)
        env[key] = str(destination.resolve())
    env['MAGIC_TEST_ENGINE'] = str(engine)
    env['MAGIC_TEST_RUN_ID'] = Path(area).name
    env['CONDA_DLL_SEARCH_MODIFICATION_ENABLE'] = '1'
    env['PYTHONIOENCODING'] = 'utf-8'
    env['PYTHONUTF8'] = '1'
    env['PATH'] = str(Path(sys.executable).parent)+os.pathsep+env.get('PATH', '')
    env.pop('SSLKEYLOGFILE', None)
    return env


def command_for(target, root, area, engine, attempt=1):
    run_id = area.name if attempt == 1 else area.name+'_retry'+str(attempt)
    args = [a.replace('{run}', run_id).replace('{saves}', 'res://.tools/r3-title/full-saves/'+run_id)
            for a in target.args]
    if target.group == 'unittest':
        return [sys.executable, '-B', '-m', 'unittest', 'discover', '-s', target.path, '-p', 'test_*.py', '-v']
    extension = Path(target.path).suffix
    if extension == '.gd':
        command = [str(engine)]
        if target.phase != 'gpu':
            command.append('--headless')
        native = area/'logs'/(hashlib.sha256(target.identity.encode()).hexdigest()[:16]+f'-{attempt}.native.log')
        command.extend(['--path', str(root), '--log-file', str(native), '--script', 'res://'+target.path])
        return command + (['--', *args] if args else [])
    if extension == '.py':
        return [sys.executable, '-B', target.path, *args]
    if extension == '.cjs':
        return ['node', target.path, *args]
    if extension == '.ps1':
        shell = 'powershell.exe' if os.name == 'nt' else 'pwsh'
        return [shell, '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', target.path, *args]
    raise ValueError('Unsupported target: '+target.path)


def check_counts(output):
    checks = sum(int(n) for n in re.findall(r'(\d+)\s+checks?\s*,\s*\d+\s+failures?', output))
    python = sum(int(n) for n in re.findall(r'Ran (\d+) tests? in ', output))
    return {'checks': checks, 'python_tests': python}


def run_process(command, root, env, godot=False):
    process = subprocess.Popen(command, cwd=root, env=env, stdout=subprocess.PIPE,
                               stderr=subprocess.STDOUT, text=True, encoding='utf-8', errors='replace',
                               start_new_session=godot and os.name != 'nt',
                               creationflags=subprocess.CREATE_NEW_PROCESS_GROUP if godot and os.name == 'nt' else 0)
    def terminate():
        # The Windows console executable owns a separate engine child. Terminate
        # only this invocation's tree so its inherited stdout pipe also closes.
        if godot and os.name == 'nt':
            subprocess.run(['taskkill.exe', '/PID', str(process.pid), '/T', '/F'],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        elif godot:
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        if process.poll() is None:
            process.kill()
    output = []
    try:
        for line in process.stdout:
            output.append(line)
            if godot and re.search(r'SCRIPT ERROR:|ERROR:', line):
                terminate()
                output.append(process.stdout.read())
                break
        return process.wait(), ''.join(output)
    finally:
        process.stdout.close()
        if process.poll() is None:
            terminate(); process.wait()


def run_target(target, root, area, engine, attempt=1):
    (area/'logs').mkdir(parents=True, exist_ok=True)
    name = hashlib.sha256(target.identity.encode()).hexdigest()[:16]
    log = area/'logs'/f'{name}-{attempt}.log'
    env = isolated_environment(area, (target.serial or target.identity)+f'/attempt{attempt}', engine)
    command = command_for(target, root, area, engine, attempt)
    start = time.perf_counter()
    try:
        code, output = run_process(command, root, env, godot=Path(target.path).suffix == '.gd')
    except OSError as error:
        code, output = 127, str(error)
    log.write_text(output, encoding='utf-8')
    return {'target': target.key, 'identity': target.identity, 'phase': target.phase,
            'serial': target.serial, 'seconds': round(time.perf_counter()-start, 6),
            'exit_code': code, 'passed': output_passes(code, output, Path(target.path).suffix == '.gd'),
            'uid_warning': target.group != 'unittest' and uid_warning(output), 'attempt': attempt, 'log': str(log),
            **check_counts(output)}


def run_targets(targets, root, area, engine, jobs=4, fail_fast=False, attempt=1):
    """Quick is strictly sequential; serial entries are barriers on both sides."""
    rows = []
    def report(row):
        print(f'{"PASS" if row["passed"] else "FAIL"} {row["seconds"]:8.2f}s '
              f'[{row["phase"]}] {row["target"]}', flush=True)
        if not row['passed']:
            print(Path(row['log']).read_text(encoding='utf-8'), flush=True)
    batch = []
    def flush():
        if not batch:
            return
        with ThreadPoolExecutor(max_workers=jobs) as pool:
            futures = {pool.submit(run_target, t, root, area, engine, attempt): t for t in batch}
            completed = {}
            for future in as_completed(futures):
                row = future.result(); completed[futures[future].identity] = row; report(row)
            rows.extend(completed[t.identity] for t in batch)
        batch.clear()
    for target in targets:
        if fail_fast or target.serial:
            flush()
            row = run_target(target, root, area, engine, attempt)
            rows.append(row); report(row)
            if fail_fast and not row['passed']:
                break
        else:
            batch.append(target)
    flush()
    return rows


def import_fingerprint(root):
    # Committed asset trees detect pulls/checkouts even when origin...HEAD is empty.
    tree = subprocess.check_output(['git', 'ls-tree', 'HEAD', '--', 'assets', 'project.godot', 'export_presets.cfg'], cwd=root)
    records = subprocess.check_output(['git', 'ls-tree', '-r', '-z', 'HEAD'], cwd=root).split(b'\0')
    tree += b'\0'.join(record for record in records if record.endswith(b'.import'))
    working = subprocess.check_output(['git', 'diff', '--name-only', '-z', 'HEAD'], cwd=root)
    untracked = subprocess.check_output(['git', 'ls-files', '--others', '--exclude-standard', '-z'], cwd=root)
    digest = hashlib.sha256(tree)
    for raw in sorted(set((working+untracked).split(b'\0'))-{b''}):
        path = root/raw.decode('utf-8')
        relative = raw.decode('utf-8')
        if not needs_import([relative], cache_ready=True):
            continue
        digest.update(raw)
        digest.update(path.read_bytes() if path.is_file() else b'<deleted>')
    return digest.hexdigest()


def cache_ready(root):
    if not all((root/'.godot'/p).exists() for p in ['imported', 'uid_cache.bin', 'global_script_class_cache.cfg']):
        return False
    names = subprocess.check_output(['git', 'ls-files', '-z'], cwd=root).decode('utf-8').split('\0')
    found = False
    for name in names:
        if not name.endswith('.import') or not (root/name[:-7]).is_file():
            continue
        text = (root/name).read_text(encoding='utf-8')
        outputs = re.search(r'^dest_files=\[(.*?)\]', text, re.M | re.S)
        if outputs:
            for destination in re.findall(r'"res://([^"]+)"', outputs[1]):
                found = True
                payload = root/destination
                if not payload.is_file() or payload.stat().st_size == 0:
                    return False
    return found


def import_project(root, area, engine):
    print('IMPORT: refreshing Godot cache', flush=True)
    start = time.perf_counter()
    code, output = run_process([str(engine), '--headless', '--path', str(root), '--import'],
                               root, isolated_environment(area, 'import', engine), godot=True)
    log = area/('import-'+uuid.uuid4().hex[:6]+'.log')
    log.write_text(output, encoding='utf-8')
    if not output_passes(code, output, godot=True):
        raise RuntimeError(f'Godot import failed: {log}\n{output}')
    return round(time.perf_counter()-start, 6)


def execute_with_recovery(targets, root, area, engine, jobs, fail_fast, refresh, record=lambda rows: None):
    rows = run_targets(targets, root, area, engine, jobs, fail_fast)
    record(rows)
    warnings = {r['identity'] for r in rows if r['uid_warning']}
    if not warnings:
        return rows, []
    print('UID warning: one cache recovery import; retaining initial logs', flush=True)
    refresh()
    stopping = rows[-1] if fail_fast and rows and not rows[-1]['passed'] else None
    if stopping and not stopping['uid_warning']:
        return rows, []
    serials = {t.serial for t in targets if t.identity in warnings and t.serial}
    completed = {r['identity'] for r in rows}
    retry = [t for t in targets if t.identity in warnings or (t.serial and t.serial in serials)
             or (stopping and t.identity not in completed)]
    # One traversal of original order: no duplicate pending members of a serial group.
    attempts = run_targets(retry, root, area, engine, jobs, fail_fast, attempt=2)
    initial = [r for r in rows if r['identity'] in {t.identity for t in retry}]
    replacements = {r['identity']: r for r in attempts}
    rows = [replacements.get(r['identity'], r) for r in rows]
    rows += [r for r in attempts if r['identity'] not in completed]
    record(rows)
    return rows, initial


def optional_art(targets, root, area):
    enabled, skipped, cache = [], [], {}
    for target in targets:
        if not target.group.startswith('local:'):
            enabled.append(target); continue
        config_path = target.group.removeprefix('local:')
        if config_path not in cache:
            config = json.loads((root/config_path).read_text(encoding='utf-8'))
            if 'local_audit_descriptor' not in config:
                cache[config_path] = True
            else:
                if not isinstance(config['local_audit_descriptor'], str):
                    raise ValueError('Local art descriptor must be a path')
                run = subprocess.run([sys.executable, '-B', str(root/'tools/art/local_audit.py'),
                                      '--workspace', str(root), '--descriptor', config['local_audit_descriptor']],
                                     cwd=root, capture_output=True, text=True, encoding='utf-8')
                if run.returncode:
                    raise RuntimeError('Optional art audit metadata is corrupt: '+run.stderr)
                status = json.loads(run.stdout)
                cache[config_path] = status['status'] not in ('retired', 'skipped')
                if not cache[config_path]:
                    print('SKIP LOCAL ART (unchanged legacy policy): '+config_path+' / '+status['code'], flush=True)
        if cache[config_path]:
            enabled.append(target)
        else:
            skipped.append(target.key)
    return enabled, skipped


def find_engine(root):
    lock = json.loads((root/'scripts/dev/toolchain.json').read_text(encoding='utf-8'))
    name = f'Godot_v{lock["version"]}-stable_win64_console.exe' if os.name == 'nt' else f'Godot_v{lock["version"]}-stable_linux.x86_64'
    engine = Path(os.environ.get('MAGIC_TEST_ENGINE', str(root/'.tools/godot'/name))).resolve()
    actual = subprocess.check_output([str(engine), '--version'], text=True).strip()
    if actual != lock['version_output']:
        raise ValueError(f'Engine version differs from toolchain.json: {actual}')
    return engine


def source_fingerprint(root):
    digest = hashlib.sha256(subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=root))
    digest.update(subprocess.check_output(['git', 'diff', '--binary', 'HEAD'], cwd=root))
    for name in subprocess.check_output(['git', 'ls-files', '--others', '--exclude-standard', '-z'], cwd=root).split(b'\0'):
        if not name:
            continue
        path = root/name.decode('utf-8')
        if name.startswith((b'.tools/', b'.godot/')):
            continue
        digest.update(name)
        if path.is_file():
            digest.update(path.read_bytes())
    return digest.hexdigest()


def write_summary(root, area, receipt, start):
    rows = receipt.get('results', [])
    receipt.update(seconds=round(time.perf_counter()-start, 6), executed=len(rows),
                   failed=sum(not r['passed'] for r in rows),
                   checks=sum(r['checks'] for r in rows), python_tests=sum(r['python_tests'] for r in rows))
    receipt['exit_code'] = int(bool(receipt['failed'] or receipt.get('infrastructure_error')))
    (area/'summary.json').write_text(json.dumps(receipt, indent=2, ensure_ascii=False)+'\n', encoding='utf-8')
    latest = root/'.tools/test-runs'/('latest-'+receipt['requested']+'.json')
    latest.write_text(json.dumps({'summary': str(area/'summary.json')}), encoding='utf-8')
    with (area/'timings.csv').open('w', newline='', encoding='utf-8-sig') as stream:
        writer = csv.DictWriter(stream, fieldnames=['target', 'phase', 'serial', 'seconds', 'passed', 'checks', 'python_tests', 'log'], extrasaction='ignore')
        writer.writeheader(); writer.writerows(sorted(rows, key=lambda r: -r['seconds']))
    print('\nTARGET TIMINGS (seconds, descending)', flush=True)
    for row in sorted(rows, key=lambda r: -r['seconds']):
        print(f'{row["seconds"]:9.3f} {"PASS" if row["passed"] else "FAIL"} {row["phase"]:8} {row["target"]}', flush=True)
    print(f'Suite targets: {len(rows)} executed, {receipt["failed"]} failed; '
          f'{receipt["seconds"]:.2f}s; checks={receipt["checks"]}, python_tests={receipt["python_tests"]}; '
          f'runner_errors={int(bool(receipt.get("infrastructure_error")))}', flush=True)
    print('RECEIPT '+str(area/'summary.json'), flush=True)
    return receipt['exit_code']


def main(argv=None, root=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--level', choices=['quick', 'standard', 'full'], required=True)
    parser.add_argument('--jobs', type=int, default=4)
    parser.add_argument('--plan', action='store_true', help='Validate and print selection without running tests')
    parser.add_argument('--benchmark-ui', help='Explicit benchmark only: simulate one UI path; receipt is marked simulated')
    args = parser.parse_args(argv)
    start = time.perf_counter()
    root = Path(root or ROOT).resolve()
    area = root/'.tools/test-runs'/('test_'+uuid.uuid4().hex)
    receipt = {'version': 1, 'requested': args.level, 'level': args.level,
               'results': [], 'selected': [], 'import_seconds': 0.0, 'import_count': 0}
    if not args.plan:
        area.mkdir(parents=True)
    try:
        targets = load_targets(root)
        config = validate_map(json.loads((root/'tests/suites/map.json').read_text(encoding='utf-8')), root, targets)
        reasons = []
        try:
            changed = changed_files(root)
        except RuntimeError as error:
            changed = None; reasons.append(str(error)+'; using Standard and refreshing imports')
        simulated = bool(args.benchmark_ui)
        if simulated and (args.level != 'quick' or not args.benchmark_ui.startswith('scripts/ui/')
                          or '..' in Path(args.benchmark_ui).parts or not (root/args.benchmark_ui).is_file()):
            raise ValueError('--benchmark-ui requires Quick and one existing scripts/ui/ file')
        selection_diff = [args.benchmark_ui] if simulated else changed
        requested = 'standard' if changed is None and args.level == 'quick' else args.level
        selected, level, selection_reasons = select_targets(targets, config, selection_diff or [], requested)
        reasons.extend(selection_reasons)
        for reason in reasons:
            print(reason, flush=True)
        jobs = effective_jobs(args.jobs)
        if args.plan:
            print(json.dumps({'level': level, 'jobs': jobs, 'simulated': simulated,
                              'changed': selection_diff, 'targets': [t.identity for t in selected]}, indent=2))
            return 0
        receipt.update(commit=subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=root, text=True).strip(),
                       source_fingerprint=source_fingerprint(root), level=level, jobs=jobs, simulated=simulated,
                       changed=selection_diff, reasons=reasons, selected=[t.identity for t in selected])
        if simulated:
            print('BENCHMARK ONLY: simulated UI diff; not a task-completion acceptance receipt', flush=True)
        engine = find_engine(root)
        os.environ['PYTHONPATH'] = os.pathsep.join(str(p) for p in [root, root/'.tools/r4-b/python', os.environ.get('PYTHONPATH', '')] if str(p))
        selected, skipped = optional_art(selected, root, area)
        receipt.update(legacy_optional_skips=skipped, selected=[t.identity for t in selected])
        print(f'TEST RUN {area.name} level={level} jobs={jobs} targets={len(selected)}', flush=True)
        state_path = root/'.tools/test-runs/import-state.json'
        ready = cache_ready(root)
        fingerprint = import_fingerprint(root)
        state = json.loads(state_path.read_text()) if state_path.exists() else {}
        should_import = (changed is None or not ready or (state and state.get('fingerprint') != fingerprint)
                         or (not state and needs_import(changed, ready)))
        def refresh():
            receipt['import_count'] += 1
            receipt['import_seconds'] += import_project(root, area, engine)
            state_path.write_text(json.dumps({'fingerprint': fingerprint}), encoding='utf-8')
        if should_import:
            refresh()
        else:
            print('IMPORT: reusing existing .godot cache', flush=True)
            state_path.write_text(json.dumps({'fingerprint': fingerprint}), encoding='utf-8')
        rows, initial = execute_with_recovery(selected, root, area, engine, jobs, level == 'quick', refresh,
                                              record=lambda rows: receipt.update(results=rows))
        receipt.update(results=rows, initial_uid_attempts=initial)
    except (ValueError, RuntimeError, OSError, subprocess.SubprocessError) as error:
        if args.plan:
            raise
        receipt['infrastructure_error'] = str(error)
        print('TEST RUNNER ERROR: '+str(error), file=sys.stderr, flush=True)
    return write_summary(root, area, receipt, start)


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (ValueError, RuntimeError, OSError, subprocess.SubprocessError) as error:
        print('TEST RUNNER ERROR: '+str(error), file=sys.stderr)
        raise SystemExit(1)
