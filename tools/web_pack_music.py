"""Prepare optional, verified Web music inside the isolated export staging tree."""

import json
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

import web_audio


FIXTURE_CONFIG = web_audio.ROOT / 'data/build/web_music_fixture.json'


def validate_fixture_config(config):
    if (type(config) is not dict
            or set(config) != {'version', 'duration_seconds', 'sample_rate_hz', 'volume', 'channels', 'track_frequencies_hz'}
            or type(config['version']) is not int or config['version'] != 1
            or type(config['duration_seconds']) is not int or not 30 <= config['duration_seconds'] <= 120
            or type(config['sample_rate_hz']) is not int or config['sample_rate_hz'] not in (44100, 48000)
            or type(config['volume']) not in (float, int) or not 0 < config['volume'] <= 1
            or type(config['channels']) is not int or config['channels'] not in (1, 2)):
        raise ValueError('Invalid Web music fixture config')
    frequencies = config['track_frequencies_hz']
    if (type(frequencies) is not dict or not frequencies
            or any(type(track) is not str or not re.fullmatch(r'[a-z0-9_]+', track) for track in frequencies)
            or any(type(hz) is not int or not 100 <= hz <= 2000 for hz in frequencies.values())
            or len(set(frequencies.values())) != len(frequencies)):
        raise ValueError('Invalid Web music fixture track frequencies')


def load_fixture_config():
    config = json.loads(FIXTURE_CONFIG.read_text(encoding='utf8'))
    validate_fixture_config(config)
    return config


def _ffmpeg():
    program = shutil.which("ffmpeg")
    if not program:
        raise RuntimeError("ffmpeg with libvorbis is required for Web music")
    return program


def _encode(inputs, output):
    subprocess.run([_ffmpeg(), "-hide_banner", "-loglevel", "error", "-nostdin",
                    *inputs, "-map_metadata", "-1", "-c:a", "libvorbis",
                    "-q:a", "4", "-y", str(output)], check=True)


def prepare_music(stage, area, files, fixture=False):
    if fixture:
        config = load_fixture_config()
        frequencies = config['track_frequencies_hz']
        destinations = {Path(name).stem: stage / name for name in sorted(files)}
        if frequencies.keys() != destinations.keys():
            raise ValueError('Web music fixture tones must match the authorized track IDs')
        # Synthesize a distinct phase-aligned tone per track. Production proof is absent.
        with tempfile.TemporaryDirectory(prefix='music-fixture-', dir=area) as temporary:
            for track, destination in destinations.items():
                tone = Path(temporary) / destination.name
                _encode(['-f', 'lavfi', '-i', f"sine=frequency={frequencies[track]}:"
                         f"sample_rate={config['sample_rate_hz']}:duration={config['duration_seconds']}",
                         '-af', f"volume={config['volume']}", '-ac', str(config['channels']),
                         '-fflags', '+bitexact'], tone)
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(tone, destination)
        return
    for name in sorted(files):
        source = stage / name
        target = source.with_suffix(".vorbis-q4.ogg")
        _encode(["-i", str(source), "-vn"], target)
        target.replace(source)


def music_sources(with_music, fixture=False):
    if fixture:
        bundle = web_audio.load()
        web_audio.check_selection(web_audio.ROOT, bundle)
        return {row['path'] for row in bundle['tracks']}
    return web_audio.selected_paths() if with_music else set()
