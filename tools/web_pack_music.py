"""Prepare optional, verified Web music inside the isolated export staging tree."""
import shutil
import subprocess

import web_audio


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
        # One locally synthesized test source can exercise all routed music slots.
        # It stays under the ignored build directory; production proof is absent.
        source = area / "test-tone.ogg"
        _encode(["-f", "lavfi", "-i", "sine=frequency=220:sample_rate=44100:duration=4",
                 "-af", "volume=0.45", "-ac", "2"], source)
        for name in sorted(files):
            destination = stage / name
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, destination)
        return
    for name in sorted(files):
        source = stage / name
        target = source.with_suffix(".vorbis-q4.ogg")
        _encode(["-i", str(source), "-vn"], target)
        target.replace(source)


def music_sources(with_music, fixture=False):
    if fixture:
        return {row["path"] for row in web_audio.load()["tracks"]}
    return web_audio.selected_paths() if with_music else set()
