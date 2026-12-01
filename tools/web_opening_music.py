"""Package and verify the separately fetched Web music tracks."""

import hashlib
import json
import math
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

from music_build import selected_tracks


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


def opening_sources(root, stage, music_paths):
    catalog = read_json(root, 'data/audio.json')
    selected = selected_tracks(catalog)
    if not catalog['enabled']:
        raise ValueError('Invalid opening music source catalog: music is disabled')
    title_slot = catalog['routing']['page_slots']['title']
    title_track = catalog['slots'][title_slot]['track_id']
    relative_paths = {row['id']: row['runtime_path'].removeprefix('res://') for row in selected}
    if set(music_paths) != set(relative_paths.values()):
        raise ValueError('Web opening music sources must match all selected routes')
    sources = {track: stage / relative for track, relative in relative_paths.items()}
    stage_root = stage.resolve()
    for track, source in sources.items():
        if not source.is_file() or not source.resolve().is_relative_to(stage_root):
            raise ValueError(f'Missing or unverified staged opening music source: {track}')
    if not in_range(catalog['crossfade_seconds'], 0, 10):
        raise ValueError('Invalid opening music crossfade duration')
    return title_track, sources, catalog['crossfade_seconds']


def ffmpeg(arguments, **kwargs):
    program = shutil.which('ffmpeg')
    if not program:
        raise RuntimeError('ffmpeg with libmp3lame is required for Web opening music')
    subprocess.run([program, '-hide_banner', '-loglevel', 'error', '-nostdin', *arguments],
                   check=True, **kwargs)


def encode_tracks(sources, output, bitrate):
    tracks = {}
    # MP3 needs a seekable output for encoder delay and padding (Xing/Info).
    # Keep temporary files outside the public output and delete them on exit.
    with tempfile.TemporaryDirectory(prefix='magicstore-opening-music-') as temporary:
        directory = Path(temporary)
        clear_mp3 = directory / 'track.mp3'
        for track, source in sources.items():
            ffmpeg(['-i', str(source), '-map', '0:a:0', '-map_metadata', '-1',
                    '-c:a', 'libmp3lame', '-ar', '44100', '-b:a', f'{bitrate}k',
                    '-write_xing', '1', str(clear_mp3)])
            payload = PAYLOAD_PREFIX + clear_mp3.read_bytes().translate(PAYLOAD_XOR)
            clear_mp3.unlink()
            digest = hashlib.sha256(payload).hexdigest()
            filename = f'opening-music-{digest}.bin'
            (directory / filename).write_bytes(payload)
            tracks[track] = {'file': filename, 'sha256': digest, 'bytes': len(payload)}
        for source in directory.iterdir():
            shutil.copyfile(source, output / source.name)
    return tracks


def build_opening_music(root, stage, output, music_paths, user_dir):
    config = load_config(root)
    if not music_paths:
        return None
    title_track, sources, crossfade = opening_sources(root, stage, music_paths)
    audio = read_json(root, 'data/ui/audio.json')
    volume = audio['defaults']['music']
    if not in_range(volume, 0, 1):
        raise ValueError('Invalid default volume for opening music')
    presentation_file = settings_file(root, user_dir)
    tracks = encode_tracks(sources, output, config['bitrate_kbps'])
    return {'track_id': title_track, 'tracks': tracks, 'volume': volume,
            'fade_in_seconds': config['fade_in_seconds'], 'crossfade_seconds': crossfade,
            'settings_file': presentation_file, 'timeout_seconds': config['timeout_seconds']}


def verify_opening_music(output, metadata):
    filenames = {path.name for path in output.glob('opening-music-*.bin')}
    if metadata is None:
        if filenames:
            raise ValueError('Unexpected opening music payload in a music-free build')
        return
    tracks = metadata.get('tracks')
    if type(tracks) is not dict or metadata.get('track_id') not in tracks:
        raise ValueError('Missing title in Web opening music metadata')
    files = {}
    for track, entry in tracks.items():
        digest = entry['sha256']
        filename = f'opening-music-{digest}.bin'
        if (type(digest) is not str or not re.fullmatch(r'[0-9a-f]{64}', digest)
                or entry['file'] != filename or type(entry['bytes']) is not int
                or entry['bytes'] <= len(PAYLOAD_PREFIX)):
            raise ValueError(f'Invalid Web opening music metadata: {track}')
        if filename in files and entry != files[filename]:
            raise ValueError(f'Inconsistent Web opening music metadata: {track}')
        files[filename] = entry
    if filenames != set(files):
        raise ValueError('Missing or unexpected Web opening music payload')
    for filename, entry in files.items():
        payload = (output / filename).read_bytes()
        if (len(payload) != entry['bytes'] or not payload.startswith(PAYLOAD_PREFIX)
                or hashlib.sha256(payload).hexdigest() != entry['sha256']):
            raise ValueError(f'Web opening music payload integrity check failed: {filename}')
        clear_mp3 = payload[len(PAYLOAD_PREFIX):].translate(PAYLOAD_XOR)
        ffmpeg(['-xerror', '-f', 'mp3', '-i', 'pipe:0', '-map', '0:a:0', '-f', 'null', '-'], input=clear_mp3)
