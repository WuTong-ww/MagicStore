"""Validated suite manifests and conservative selection from the complete git diff."""
from dataclasses import dataclass, replace
from fnmatch import fnmatchcase
from pathlib import Path, PurePosixPath
import subprocess


@dataclass(frozen=True)
class Target:
    path: str
    args: tuple = ()
    group: str = ''
    suites: tuple = ()
    phase: str = 'headless'
    serial: str = ''

    @property
    def key(self):
        return '|'.join((self.path, *self.args))

    @property
    def identity(self):
        return self.phase + ':' + self.key


def safe_path(value, pattern=False):
    return (isinstance(value, str) and bool(value.strip()) and '\\' not in value
            and ':' not in value and not value.startswith('/')
            and '..' not in PurePosixPath(value).parts
            and (pattern or not any(c in value for c in '*?[')))


def path_matches(path, pattern):
    parts, globs = path.split('/'), pattern.split('/')
    def match(i, j):
        if j == len(globs):
            return i == len(parts)
        if globs[j] == '**':
            return match(i, j+1) or (i < len(parts) and match(i+1, j))
        return i < len(parts) and fnmatchcase(parts[i], globs[j]) and match(i+1, j+1)
    return match(0, 0)


def load_targets(root):
    root = Path(root)
    manifests = sorted((root/'tests/suites').glob('*.txt'))
    if not manifests:
        raise ValueError('No test suite manifests found')
    targets, known, discovered = [], {}, {}
    for manifest in manifests:
        lines = manifest.read_text(encoding='utf-8-sig').splitlines()
        serial_patterns = [line.removeprefix('# serial:').strip()
                           for line in lines if line.startswith('# serial:')]
        matched = set()
        for raw in lines:
            line = raw.strip()
            if not line or line.startswith('#'):
                continue
            fields = [part.strip() for part in line.split('|')]
            group, path, args = ('', fields[0], ()) if len(fields) == 1 else (fields[0], fields[1], tuple(fields[2:]))
            path = path.removeprefix('res://')
            if (not safe_path(path) or not path.startswith(('tests/', 'scripts/dev/', 'tools/'))
                    or not (root/path).exists() or any(not arg for arg in args)):
                raise ValueError(f'Invalid test target in {manifest.name}: {line}')
            if group == 'unittest':
                if not (root/path).is_dir() or args:
                    raise ValueError(f'Invalid unittest discovery: {line}')
            elif Path(path).suffix not in ('.gd', '.py', '.cjs', '.ps1'):
                raise ValueError(f'Unsupported test target: {line}')
            phase = 'gpu' if group == 'gpu' else 'export' if group == 'export' else 'headless'
            serial = ''
            for pattern in serial_patterns:
                if path_matches(path, pattern) or path_matches(group, pattern) or path_matches(group+':'+path, pattern):
                    serial = serial or pattern
                    matched.add(pattern)
            if phase != 'headless':
                serial = phase
            target = Target(path, args, group, (manifest.name,), phase, serial)
            key = target.identity
            existing = known.get(key, discovered.get(key))
            if existing is not None:
                old = targets[existing]
                if serial and old.serial and old.serial != serial:
                    raise ValueError(f'Conflicting serial groups: {target.key}')
                targets[existing] = replace(old, suites=tuple(dict.fromkeys((*old.suites, manifest.name))),
                                            serial=old.serial or serial)
                continue
            known[key] = len(targets)
            targets.append(target)
            if group == 'unittest':
                for child in sorted((root/path).glob('test_*.py')):
                    discovered[phase+':'+child.relative_to(root).as_posix()] = len(targets)-1
        if set(serial_patterns) != matched:
            raise ValueError(f'Unmatched serial metadata in {manifest.name}: {set(serial_patterns)-matched}')
    return targets


def validate_map(config, root, targets):
    if not isinstance(config, dict) or set(config) != {'version', 'smoke', 'rules'} or type(config['version']) is not int or config['version'] != 1:
        raise ValueError('Invalid test map header')
    if not isinstance(config['smoke'], list) or not config['smoke'] or not isinstance(config['rules'], list) or not config['rules']:
        raise ValueError('Smoke tests and rules must be nonempty lists')
    headless = [t for t in targets if t.phase == 'headless']
    for pattern in config['smoke']:
        if not safe_path(pattern, pattern=True) or not any(path_matches(t.path, pattern) for t in headless):
            raise ValueError(f'Unknown or unsafe smoke selector: {pattern}')
    names = {name for t in targets for name in t.suites}
    for rule in config['rules']:
        if not isinstance(rule, dict) or set(rule) != {'paths', 'suites', 'targets'}:
            raise ValueError('Invalid test map rule fields')
        if not isinstance(rule['paths'], list) or not rule['paths']:
            raise ValueError('Rule requires changed path patterns')
        for key in ('paths', 'suites', 'targets'):
            if not isinstance(rule[key], list) or any(not safe_path(s, pattern=True) for s in rule[key]):
                raise ValueError(f'Invalid rule {key}')
        if not set(rule['suites']).issubset(names):
            raise ValueError(f'Unknown suite in map: {rule["suites"]}')
        for pattern in rule['targets']:
            if not any(path_matches(t.path, pattern) for t in headless):
                raise ValueError(f'Unknown test selector: {pattern}')
    return config


def select_targets(targets, config, changed, level):
    if level not in ('quick', 'standard', 'full'):
        raise ValueError('Unknown test level')
    if level != 'quick':
        chosen = [t for t in targets if level == 'full' or t.phase == 'headless']
        return sorted(chosen, key=lambda t: {'headless': 0, 'gpu': 1, 'export': 2}[t.phase]), level, []
    patterns, names, reasons = list(config['smoke']), set(), []
    for path in changed:
        own_tests = [t for t in targets if t.phase == 'headless'
                     and (t.path == path or (t.group == 'unittest' and path.startswith(t.path+'/')))]
        patterns.extend(t.path for t in own_tests)
        matches = [r for r in config['rules'] if any(path_matches(path, p) for p in r['paths'])]
        if not matches and not own_tests:
            reasons.append('Unmapped change; falling back to Standard: '+path)
        for rule in matches:
            patterns.extend(rule['targets']); names.update(rule['suites'])
    if reasons:
        return [t for t in targets if t.phase == 'headless'], 'standard', reasons
    selected = [t for t in targets if t.phase == 'headless'
                and (names.intersection(t.suites) or any(path_matches(t.path, p) for p in patterns))]
    # A selected restart reader must always retain the writer in the same serial group.
    scopes = {t.serial for t in selected if t.serial}
    selected = [t for t in targets if t in selected or (t.phase == 'headless' and t.serial in scopes and t.serial)]
    return selected, 'quick', reasons


def changed_files(root):
    commands = [('diff', '--name-only', '-z', '--no-renames', 'origin/codex/round4...HEAD'),
                ('diff', '--cached', '--name-only', '-z', '--no-renames'),
                ('diff', '--name-only', '-z', '--no-renames'),
                ('ls-files', '--others', '--exclude-standard', '-z')]
    names = set()
    for args in commands:
        result = subprocess.run(['git', *args], cwd=root, capture_output=True)
        if result.returncode:
            raise RuntimeError('Cannot determine changed files: '+result.stderr.decode('utf-8', errors='replace').strip())
        names.update(n.decode('utf-8') for n in result.stdout.split(b'\0') if n)
    return sorted(names)


def needs_import(changed, cache_ready):
    return not cache_ready or any(path.startswith('assets/') or path.endswith('.import')
                                  or path in ('project.godot', 'export_presets.cfg') for path in changed)
