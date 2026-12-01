"""Build the 30-second portrait cut straight from the verified Movie Maker take."""

from argparse import ArgumentParser
from hashlib import file_digest
from math import isfinite
from pathlib import Path
import json
import re
import shutil
import tempfile

import edit


TITLE = "零点杂货铺_演示_30秒竖版_1080x1920.mp4"


def portrait_cut(plan, markers):
    settings = plan["portrait_plan"]
    width, height = settings["width"], settings["height"]
    fps = plan["fps"]
    if (width, height, settings["length"], fps) != (1080, 1920, 30, 30):
        raise ValueError("The portrait release requires 1080x1920, 30 seconds and 30 fps.")
    if settings["paper"].upper() != "#EFE3C8" or settings["subtitle_scale"] != 1.4:
        raise ValueError("The portrait release requires the paper color and 1.4x subtitles.")
    selections = settings["shots"]
    ids = [shot["id"] for shot in selections]
    montage = {"commission", "market", "gather", "craft", "study", "exterior_daily"}
    if (len(ids) != 9 or len(set(ids)) != 9 or ids[:5] != ["exterior_open", "cover_open", "cards", "deductions", "echo"]
            or set(ids[5:8]) - montage or ids[-1] != "cover_close"):
        raise ValueError("The portrait cut requires the opening, case, three montage shots and end card.")
    by_id = {shot["id"]: shot for shot in plan["shots"]}
    shots = []
    time, last_caption = 0, 0
    for index, selection in enumerate(selections):
        shot_id, length = selection["id"], selection["duration"]
        source, marker = by_id[shot_id], markers[shot_id]
        start, end = selection["range"]
        mapping = source.get("edit_source", source["source"]) / source["length"]
        seek = marker["edit_start_frame"] / fps + source.get("source_offset", 0) + start * mapping
        duration = (end - start) * mapping
        frame_count = length * fps
        if length <= 0 or abs(frame_count - round(frame_count)) > 1e-8:
            raise ValueError(f"Portrait shot length is not an exact frame count: {shot_id}")
        if not (marker["start_frame"] / fps - 1e-8 <= seek
                and seek + duration <= marker["end_frame"] / fps + 1e-8
                and 0.5 <= duration / length <= 4):
            raise ValueError(f"Portrait cut exceeds its source marker or speed limit: {shot_id}")
        if selection.get("dissolve") and (index in {0, 5, 6, 7} or length <= plan["fade"]):
            raise ValueError(f"Invalid dissolve placement: {shot_id}")
        if selection.get("camera") and not source.get("camera"):
            raise ValueError(f"No approved camera framing to reuse: {shot_id}")
        picture_height = width * plan["height"] / plan["width"]
        if "crop" in selection:
            x, y, crop_width, crop_height = selection["crop"]
            if not (0 <= x < x + crop_width <= plan["width"] and 0 <= y < y + crop_height <= plan["height"]):
                raise ValueError(f"Portrait crop exceeds the source frame: {shot_id}")
            picture_height = width * crop_height / crop_width
        center = height * settings["picture_center_y"]
        caption_y = height * settings["subtitle_y"]
        if center - picture_height / 2 < 0 or center + picture_height / 2 + 56 >= caption_y or caption_y + 56 >= height:
            raise ValueError(f"Picture or subtitle would exceed the paper layout: {shot_id}")
        shot = dict(selection, length=length, seek=seek, media_duration=duration,
                    subtitle="", sfx_relative_db=source["sfx_relative_db"])
        if "caption" in selection:
            first, last = selection["caption"]
            if not (source["subtitle"] and 0 <= first < length and time + first >= last_caption
                    and last <= length + (1 if shot_id == "commission" else 0)
                    and last - first - 2 * plan["subtitle_fade"] >= 1.8):
                raise ValueError(f"Invalid portrait subtitle timing: {shot_id}")
            shot["subtitle"] = source["subtitle"]
            shot["subtitle_window"] = first, last, settings["subtitle_y"]
            last_caption = time + last
        if selection.get("camera"):
            shot["camera"] = dict(source["camera"], delay=0, transition=0)
        shots.append(shot)
        time += length

    if time != settings["length"] or last_caption > time:
        raise ValueError("The portrait timeline or captions exceed 30 seconds.")
    music = dict(plan["music"], **settings["music"])
    if not (0 < music["to_day"] < music["to_night"] < time - music["outro_fade"]):
        raise ValueError("Invalid portrait music transitions.")
    return dict(settings, duration=time, shots=shots, fps=fps, music=music,
                subtitle_fade=plan["subtitle_fade"], fade=plan["fade"])


def build_timeline(work, movie, main, cut):
    args, filters, pictures, sounds = [], [], [], []
    fps, width, height = cut["fps"], cut["width"], cut["height"]
    center = round(height * cut["picture_center_y"])
    paper = cut["paper"].replace("#", "0x")
    fade = cut["fade"]
    for index, shot in enumerate(cut["shots"]):
        length, span = shot["length"], shot["media_duration"]
        speed = span / length
        frames = round(length * fps)
        args.extend(["-ss", f"{shot['seek']:.9f}", "-t", f"{span:.9f}", "-threads", "2", "-i", str(movie)])
        frame_limit = (f"fps={fps},tpad=stop_mode=clone:stop=2,"
                       f"trim=end_frame={frames},settb=1/{fps},setpts=N,fps={fps}:eof_action=pass")
        chain = [f"setpts=(PTS-STARTPTS)/{speed:.9f}", f"fps={fps}", "setsar=1"]
        if "camera" in shot:
            chain.append(edit.camera_filter(shot["camera"], length, fps, main["width"], main["height"]))
        if "crop" in shot:
            x, y, crop_width, crop_height = shot["crop"]
            chain.append(f"crop={crop_width}:{crop_height}:{x}:{y}")
        chain.extend([f"scale={width}:-2:flags=lanczos", "setsar=1", "format=rgb24",
                      f"pad={width}:{height}:0:round({center}-ih/2):color={paper}",
                      "scale=out_range=tv:out_color_matrix=bt709,format=yuv444p",
                      "setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709",
                      frame_limit])
        video = f"[picture{index}]"
        if index + 1 < len(cut["shots"]) and cut["shots"][index + 1].get("dissolve"):
            chain.append("split=2")
            filters.append(f"[{index}:v]" + ",".join(chain) + video + f"[tail{index}]")
            filters.append(f"[tail{index}]trim=start_frame={frames-1},setpts=PTS-STARTPTS,"
                           f"tpad=stop_mode=clone:stop_duration={fade},fps={fps}[still{index}]")
        else:
            filters.append(f"[{index}:v]" + ",".join(chain) + video)
        if shot.get("dissolve"):
            blended = f"[blend{index}]"
            filters.append(f"[still{index-1}]{video}xfade=transition=fade:duration={fade}:offset=0,"
                           f"{frame_limit}{blended}")
            video = blended
        pictures.append(video)

        tempo = []
        while speed > 2:
            tempo.append("atempo=2")
            speed /= 2
        tempo.append(f"atempo={speed:.9f}")
        audio = f"[cue{index}]"
        filters.append(f"[{index}:a]asetpts=PTS-STARTPTS," + ",".join(tempo)
                       + f",afade=d=0.015,afade=t=out:st={length-0.025}:d=0.025,"
                         f"apad=whole_dur={length},atrim=end={length}{audio}")
        sounds.append(audio)

    count = len(pictures)
    outro = cut["music"]["outro_fade"]
    filters.append("".join(pictures) + f"concat=n={count}:v=1:a=0,settb=1/{fps},setpts=N,fps={fps},"
                   f"subtitles=portrait.ass:fontsdir=fonts,fade=d={cut['music']['intro_fade']},"
                   f"fade=t=out:st={cut['duration']-outro}:d={outro},{edit.DELIVERY_COLOR}[video]")
    filters.append("".join(sounds) + f"concat=n={count}:v=0:a=1[cues]")
    joined = work / "picture.mkv"
    edit.ffmpeg([*args, "-filter_complex_threads", "4", "-filter_complex", ";".join(filters),
                 "-map", "[video]", "-map", "[cues]", "-t", str(cut["duration"]),
                 *edit.ENCODE, "-threads", "6", "-c:a", "pcm_s24le", "-ar", "48000", str(joined)], work)
    return joined


def verify(final, cut, levels):
    log = edit.ffmpeg(["-xerror", "-i", str(final), "-map", "0:v", "-map", "0:a", "-f", "null", "-"], quiet=False)
    if not re.search(r"Video: h264 \(High\).*yuv420p.*1080x1920.*30 fps", log) or not re.search(
            r"Audio: aac \(LC\).*48000 Hz, stereo", log):
        raise RuntimeError("The portrait streams do not match the release specifications.")
    frames = re.findall(r"frame=\s*(\d+)", log)
    actual_count = int(frames[-1]) if frames else 0
    expected_count = cut["duration"] * cut["fps"]
    if actual_count != expected_count:
        raise RuntimeError(f"The portrait frame count is {actual_count}, expected {expected_count}.")
    measured = edit.audio_stats(final, "loudnorm=I=-16:TP=-1.8:LRA=11")
    loudness, peak = float(measured["input_i"]), float(measured["input_tp"])
    if not (isfinite(loudness) and abs(loudness + 16) <= 1 and isfinite(peak) and peak <= -1):
        raise RuntimeError(f"Portrait loudness or true peak out of range: {loudness} LUFS, {peak} dBTP.")
    return {"duration_seconds": cut["duration"], "frames": actual_count, "bytes": final.stat().st_size,
            "integrated_lufs": loudness, "true_peak_dbtp": peak, "shots": [shot["id"] for shot in cut["shots"]],
            "sfx_relative_to_music": levels}


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--markers", type=Path, default=edit.DEMO / "shots.json")
    parser.add_argument("--movie", type=Path, help="override the source path, with the same SHA-256 check")
    args = parser.parse_args()
    plan, receipt = edit.read_json(edit.PLAN), edit.read_json(args.markers)
    edit.validate(plan, receipt)
    with edit.ENCODER.open("rb") as stream:
        if file_digest(stream, "sha256").hexdigest() != edit.FFMPEG_SHA256:
            raise SystemExit("FFmpeg hash differs from docs/third-party.md.")
    movie = edit.source_movie(receipt, args.movie)
    cut = portrait_cut(plan, {span["id"]: span for span in receipt["shots"]})
    music = edit.music_sources(cut)
    edit.OUTPUT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="portrait-", dir=edit.DEMO) as scratch:
        work = Path(scratch)
        (work / "fonts").mkdir()
        shutil.copy2(edit.ROOT / "assets/fonts/LongCang-Regular.ttf", work / "fonts")
        subtitle = work / "portrait.ass"
        edit.write_subtitles(subtitle, cut["shots"], cut, True, font_scale=cut["subtitle_scale"])
        joined = build_timeline(work, movie, plan, cut)
        final = work / TITLE
        levels = edit.export_main(work, cut, joined, final, music)
        metrics = verify(final, cut, levels)
        receipt_path = work / "portrait_metrics.json"
        receipt_path.write_text(json.dumps(metrics, indent=2) + "\n", encoding="utf-8")
        for path in (final, subtitle, receipt_path):
            path.replace(edit.OUTPUT / path.name)
        print(f"{edit.OUTPUT / TITLE}: {metrics['duration_seconds']} s, {metrics['bytes']:,} bytes, "
              f"{metrics['integrated_lufs']} LUFS, {metrics['true_peak_dbtp']} dBTP", flush=True)


if __name__ == "__main__":
    main()
