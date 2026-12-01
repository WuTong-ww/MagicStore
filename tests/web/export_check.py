"""Full-tier real Web export using the existing builder and public-package checks."""
import json
from pathlib import Path
import subprocess
import sys
import uuid

ROOT = Path(__file__).resolve().parents[2]
attempt = 'test-full-'+uuid.uuid4().hex
result = subprocess.run([sys.executable, '-B', str(ROOT/'tools/web_build.py'), '--variant', 'preview',
                         '--attempt', attempt], cwd=ROOT)
if result.returncode:
    raise SystemExit(result.returncode)
receipt = ROOT/'.tools/r3-web/builds'/('preview-optimized-'+attempt)/'receipt.json'
report = json.loads(receipt.read_text(encoding='utf-8'))
assert all(stage['exit_code'] == 0 for stage in report['stages'])
assert [stage['step'] for stage in report['stages']] == ['import', 'startup-cache', 'export', 'pack-smoke', 'runtime-resources', 'deferred-packs']
output = Path(report['output'])
build_info = json.loads((output/'build-info.json').read_text(encoding='utf-8'))
assert build_info['opening_music'] is None and report['opening_music'] is None
assert 'configuration.openingMusic = null;' in (output/'index.html').read_text(encoding='utf-8')
assert not list(output.glob('opening-music-*.bin'))
public_files = ['index.html', 'index.wasm', 'loading.woff2', 'loading-small.webp', 'boot.js', 'fullscreen.js',
                'opening-music.js', 'loading_1920x1080.webp',
                'capsule_1200x630.png', 'favicon-32.png', 'favicon-180.png', 'favicon-512.png']
packs=report['packs']
assert set(packs) == {'core', 'world', 'oracle'}
assert not (output/'index.pck').exists()
public_files.extend(pack['file'] for pack in packs.values())
for name in public_files:
    assert (output/name).is_file() and (output/name).stat().st_size > 0, name
assert (output/'loading-small.webp').stat().st_size <= 150_000
print(f'FULL WEB EXPORT: {8+len(public_files)} checks, 0 failures')
