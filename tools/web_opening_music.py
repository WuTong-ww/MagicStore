"""Package and verify the separately fetched Web opening track."""

import hashlib
import json
import math
import re
import shutil
import subprocess
import tempfile
from pathlib import Path


CONFIG_PATH = 'data/build/opening_music.json'
PAYLOAD_PREFIX = b'MSB1'
PAYLOAD_XOR = bytes(value ^ 0xA5 for value in range(256))
MP3_BITRATES = {32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320}


def read_json(root, relative_path):
    return json.loads((root / relative_path).read_text(encoding='utf8'))


def in_range(value, minimum, maximum):
    return type(value) in (int, float) and minimum <= value <= maximum and math.isfinite(value)


def validate_config(config):
    if (type(config) is not dict
            or set(config) != {'version', 'bitrate_kbps', 'fade_in_seconds', 'timeout_seconds'}
            or type(config['version']) is not int or config['version'] != 1
            or type(config['bitrate_kbps']) is not int or config['bitrate_kbps'] not in MP3_BITRATES
            or not in_range(config['fade_in_seconds'], 0, 10)
            or not in_range(config['timeout_seconds'], 1, 300)):
        raise ValueError('Invalid Web opening music build config')


def load_config(root):
    config = read_json(root, CONFIG_PATH)
    validate_config(config)
    return config


def settings_file(root, user_dir):
    audio = read_json(root, 'data/ui/audio.json')
    if type(user_dir) is not str or not re.fullmatch(r'[A-Za-z0-9_-]+', user_dir):
        raise ValueError('Invalid Web user directory for opening music')
    path = audio.get('settings_path')
    if type(path) is not str or not re.fullmatch(r'user://[a-zA-Z0-9_-]+\.cfg', path):
        raise ValueError('Invalid settings path for opening music')
    return f"/userfs/{user_dir}/{path.removeprefix('user://')}"


def opening_source(root, stage, music_paths):
    catalog = read_json(root, 'data/audio.json')
    title_slot = catalog['routing']['page_slots']['title']
    track_id = catalog['slots'][title_slot]['track_id']
    if not catalog['enabled'] or type(track_id) is not str or not re.fullmatch(r'[a-z0-9_]+', track_id):
        raise ValueError('Invalid title track selection in the opening music source catalog')
    relative = f'assets/audio/music/{track_id}.ogg'
    matching_tracks = [row for row in catalog['tracks'] if row['id'] == track_id]
    source = stage / relative
    if (len(matching_tracks) != 1 or matching_tracks[0]['runtime_path'] != f'res://{relative}'
            or relative not in music_paths or not source.is_file() or not source.resolve().is_relative_to(stage.resolve())):
        raise ValueError(f'Missing or unverified staged opening music source: {track_id}')
    if not in_range(catalog['crossfade_seconds'], 0, 10):
        raise ValueError('Invalid opening music crossfade duration')
    return track_id, source, catalog['crossfade_seconds']


def ffmpeg(arguments, **kwargs):
    program = shutil.which('ffmpeg')
    if not program:
        raise RuntimeError('ffmpeg with libmp3lame is required for Web opening music')
    subprocess.run([program, '-hide_banner', '-loglevel', 'error', '-nostdin', *arguments],
                   check=True, **kwargs)


def build_opening_music(root, stage, output, music_paths, user_dir):
    config = load_config(root)
    if not music_paths:
        return None
    track_id, source, crossfade = opening_source(root, stage, music_paths)
    audio = read_json(root, 'data/ui/audio.json')
    volume = audio['defaults']['music']
    if not in_range(volume, 0, 1):
        raise ValueError('Invalid default volume for opening music')
    presentation_file = settings_file(root, user_dir)

    # MP3 needs a seekable output for encoder delay/padding (Xing/Info).
    # Keep the temporary clear file outside the public output and remove it on exit.
    with tempfile.TemporaryDirectory(prefix='magicstore-opening-music-') as directory:
        clear_mp3 = Path(directory) / 'opening.mp3'
        ffmpeg(['-i', str(source), '-map', '0:a:0', '-map_metadata', '-1',
                '-c:a', 'libmp3lame', '-ar', '44100', '-b:a', f"{config['bitrate_kbps']}k",
                '-write_xing', '1', str(clear_mp3)])
        payload = PAYLOAD_PREFIX + clear_mp3.read_bytes().translate(PAYLOAD_XOR)
    digest = hashlib.sha256(payload).hexdigest()
    filename = f'opening-music-{digest}.bin'
    (output / filename).write_bytes(payload)
    return {'file': filename, 'sha256': digest, 'bytes': len(payload), 'track_id': track_id,
            'volume': volume, 'fade_in_seconds': config['fade_in_seconds'],
            'crossfade_seconds': crossfade, 'settings_file': presentation_file,
            'timeout_seconds': config['timeout_seconds']}


def verify_opening_music(output, metadata):
    filenames = {path.name for path in output.glob('opening-music-*.bin')}
    if metadata is None:
        if filenames:
            raise ValueError('Unexpected opening music payload in a music-free build')
        return
    digest = metadata['sha256']
    filename = f'opening-music-{digest}.bin'
    if not re.fullmatch(r'[0-9a-f]{64}', digest) or filenames != {filename} or metadata['file'] != filename:
        raise ValueError('Missing or unexpected Web opening music payload')
    payload = (output / filename).read_bytes()
    if (len(payload) != metadata['bytes'] or not payload.startswith(PAYLOAD_PREFIX)
            or hashlib.sha256(payload).hexdigest() != digest):
        raise ValueError('Web opening music payload integrity check failed')
    clear_mp3 = payload[len(PAYLOAD_PREFIX):].translate(PAYLOAD_XOR)
    ffmpeg(['-xerror', '-f', 'mp3', '-i', 'pipe:0', '-map', '0:a:0', '-f', 'null', '-'], input=clear_mp3)
