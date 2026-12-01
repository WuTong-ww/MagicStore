"""Edit the isolated 720p Movie Maker rehearsal with the registered FFmpeg."""
from argparse import ArgumentParser
from hashlib import file_digest
from math import isfinite
from pathlib import Path
import json
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
PLAN = Path(__file__).with_name("plan.json")
DEMO = ROOT / ".tools" / "demo"
ENCODER = DEMO / "venv" / "Lib" / "site-packages" / "imageio_ffmpeg" / "binaries" / "ffmpeg-win-x86_64-v7.1.exe"
FFMPEG_SHA256 = "2ce797a0f88d7f067180338fb227f7b1928ea727bd9a4d7a1d022f7c52af71a3"
OUTPUT = DEMO / "out"
TITLE = "零点杂货铺_演示_720p_试样.mp4"
ENCODE = ["-c:v", "libx264", "-profile:v", "high", "-crf", "17", "-preset", "slow", "-pix_fmt", "yuv420p",
          "-color_range", "tv", "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709"]
DELIVERY_COLOR = ("scale=out_range=tv:out_color_matrix=bt709,format=yuv420p,"
                  "setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709")


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def validate(plan, receipt):
    if plan["version"] != 1 or receipt["version"] != 1 or receipt.get("probe") or receipt.get("failures"):
        raise ValueError("Editing requires a successful non-probe capture.")
    for key in ("fps", "width", "height", "seed"):
        if plan[key] != receipt[key]:
            raise ValueError(f"Mismatched capture {key}.")
    shots, spans = plan["shots"], receipt["shots"]
    by_id = {shot["id"]: shot for shot in shots}
    span_ids = {span["id"] for span in spans}
    if by_id.keys() != span_ids or len(by_id) != len(spans) or len(by_id) != len(shots):
        raise ValueError("Expected exactly one marker per planned shot.")
    end = 0
    for span in spans:
        shot = by_id[span["id"]]
        finish = span["end_frame"]
        start = span["edit_start_frame"]
        first = span["start_frame"]
        required = round(shot["source"] * plan["fps"])
        if any(type(frame) is not int for frame in (start, first, finish)):
            raise ValueError(f"Non-integer frame position for {shot['id']}.")
        if not end <= first <= start < finish or start + required > finish:
            raise ValueError(f"Invalid or too short marker for {shot['id']}.")
        end = finish
    if sum(shot["length"] for shot in shots) != 102:
        raise ValueError("The main timeline must be 102 seconds.")
    portrait = plan["portrait_plan"]
    if sum(row[1] for row in portrait["shots"]) != portrait["length"]:
        raise ValueError("The portrait plan must add up to its stated duration.")


def ffmpeg(options, work=None, quiet=True):
    """Keep filter arguments relative to their scratch folder on Windows."""
    result = subprocess.run(
        [str(ENCODER), "-hide_banner", "-nostdin", "-y", "-loglevel", "warning" if quiet else "info", *options],
        cwd=work, capture_output=True, text=True, encoding="utf-8", errors="replace",
    )
    if result.returncode:
        raise RuntimeError(result.stderr.strip())
    return result.stderr


def stamp(seconds):
    count = round(seconds * 100)
    whole, hundredths = divmod(count, 100)
    minutes, seconds = divmod(whole, 60)
    hours, minutes = divmod(minutes, 60)
    return f"{hours}:{minutes:02d}:{seconds:02d}.{hundredths:02d}"


def write_subtitles(path, shots, plan, whole_film):
    fade = round(plan["subtitle_fade"] * 1000)
    time = 0
    events = []
    for shot in shots:
        text = shot["subtitle"]
        if text:
            length = shot["length"]
            show = max(1.6, len(text) * 0.15)
            if show + fade / 500 > length:
                raise ValueError(f"Insufficient subtitle reading time in {shot['id']}.")
            held = min(length - 0.10, max(show + fade / 500, length - 1.4))
            start = (length - held) / 2
            events.append(
                f"Dialogue: 0,{stamp(time+start)},{stamp(time+start+held)},"
                rf"Default,,0,0,0,,{{\fad({fade},{fade})}}{text}"
            )
        if whole_film:
            time += shot["length"]
    header = """[Script Info]
ScriptType: v4.00+
PlayResX: 1280
PlayResY: 720
ScaledBorderAndShadow: yes

[V4+ Styles]
Format: Name,Fontname,Fontsize,PrimaryColour,SecondaryColour,OutlineColour,BackColour,Bold,Italic,Underline,StrikeOut,ScaleX,ScaleY,Spacing,Angle,BorderStyle,Outline,Shadow,Alignment,MarginL,MarginR,MarginV,Encoding
Style: Default,Long Cang,38,&H00D0EAF6,&H00D0EAF6,&H0016243A,&H8016243A,0,0,0,0,100,100,0,0,1,2,1.5,2,45,45,85,1

[Events]
Format: Layer,Start,End,Style,Name,MarginL,MarginR,MarginV,Effect,Text
"""
    path.write_text(header + "\n".join(events) + "\n", encoding="utf-8")


def segment(work, movie, plan, shot, span, index, previous):
    shot_id, length = shot["id"], shot["length"]
    speed = shot["source"] / length
    fps = plan["fps"]
    start = span["edit_start_frame"] / fps
    video = [f"setpts=(PTS-STARTPTS)/{speed}", f"fps={fps}", "setsar=1"]
    fade = plan["fade"]
    edge = shot["fade"]
    if edge in {"in", "inout"} and shot_id != "cover_open":
        video.append(f"fade=t=in:d={fade}")
    if edge in {"out", "inout"}:
        video.append(f"fade=t=out:st={length-fade}:d={fade}")
    if shot["subtitle"]:
        write_subtitles(work / "caption.ass", [shot], plan, False)
        video.append("subtitles=caption.ass:fontsdir=fonts")
    audio = []
    remaining_speed = speed
    while remaining_speed > 2.0:
        audio.append("atempo=2")
        remaining_speed /= 2
    audio.extend([f"atempo={remaining_speed}", f"volume={shot['gain_db']}dB",
                  "afade=t=in:d=0.10", f"afade=t=out:st={length-0.15}:d=0.15",
                  f"apad=whole_dur={length}"])
    options = ["-ss", f"{start:.9f}", "-i", str(movie)]
    if shot_id == "cover_open":
        # Put the exterior's last frame under the opening cover for 0.5 s.
        last = (previous["end_frame"] - 1) / fps
        options.extend(["-ss", f"{last:.9f}", "-i", str(movie)])
        graph = ("[0:v]" + ",".join(video)
                 + f",format=yuv444p[cover];[1:v]trim=end_frame=1,setpts=PTS-STARTPTS,fps={fps},"
                   f"setsar=1,format=yuv444p,tpad=stop_mode=clone:stop_duration={fade}[still];"
                   f"[still][cover]xfade=transition=fade:duration={fade}:offset=0,{DELIVERY_COLOR}[picture]")
        options.extend(["-filter_complex_threads", "1", "-filter_complex", graph, "-map", "[picture]"])
    else:
        options.extend(["-map", "0:v:0", "-vf", ",".join([*video, DELIVERY_COLOR])])
    options.extend(["-map", "0:a:0", "-af", ",".join(audio), "-t", str(length), *ENCODE,
                    "-threads", "4", "-c:a", "pcm_s16le", "-ar", "48000", f"clip_{index:02d}.mkv"])
    ffmpeg(options, work)
    print(f"{index+1:02d} {shot_id} / {length:g}s", flush=True)


def audio_stats(path, spec):
    report = ffmpeg(["-i", str(path), "-vn", "-af", spec + ":print_format=json", "-f", "null", "-"], quiet=False)
    return json.loads(report[report.rfind("{") : report.rfind("}") + 1])


def source_movie(receipt, explicit=None):
    if explicit is None:
        movie = (DEMO / receipt["movie"]).resolve(strict=True)
        if not movie.is_relative_to(DEMO / "raw"):
            raise ValueError("The recorded source must be inside the demo raw directory.")
    else:
        movie = explicit.resolve(strict=True)
    if "movie_sha256" in receipt:
        with movie.open("rb") as stream:
            if file_digest(stream, "sha256").hexdigest() != receipt["movie_sha256"]:
                raise ValueError("AVI and shot receipt are from different captures.")
    elif not (receipt.get("example") and explicit):
        raise ValueError("The shot receipt does not identify its source AVI.")
    return movie


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--markers", type=Path, default=DEMO / "shots.json")
    parser.add_argument("--movie", type=Path, help="override the source path, with the same SHA-256 check")
    parser.add_argument("--opening-markers", type=Path, help="use a verified alternate take for the first three shots")
    args = parser.parse_args()
    plan, receipt = read_json(PLAN), read_json(args.markers)
    validate(plan, receipt)
    with ENCODER.open("rb") as stream:
        if file_digest(stream, "sha256").hexdigest() != FFMPEG_SHA256:
            raise SystemExit("FFmpeg hash differs from docs/third-party.md.")
    movie = source_movie(receipt, args.movie)
    markers = {span["id"]: span for span in receipt["shots"]}
    opening = {}
    opening_movie = movie
    if args.opening_markers:
        alternate = read_json(args.opening_markers)
        validate(plan, alternate)
        opening_movie = source_movie(alternate)
        opening = {span["id"]: span for span in alternate["shots"][:3]}
        if list(opening) != [shot["id"] for shot in plan["shots"][:3]]:
            raise ValueError("The alternate take is missing the opening shots.")
    OUTPUT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="edit-", dir=DEMO) as scratch:
        work = Path(scratch)
        (work / "fonts").mkdir()
        shutil.copy2(ROOT / "assets" / "fonts" / "LongCang-Regular.ttf", work / "fonts")
        previous = None
        for index, shot in enumerate(plan["shots"]):
            shot_id = shot["id"]
            if shot_id in opening:
                segment(work, opening_movie, plan, shot, opening[shot_id], index, previous)
                previous = opening[shot_id]
            else:
                segment(work, movie, plan, shot, markers[shot_id], index, previous)
                previous = markers[shot_id]
        (work / "clips.txt").write_text(
            "".join(f"file clip_{index:02d}.mkv\n" for index in range(len(plan["shots"]))), encoding="ascii"
        )
        joined = work / "joined.mkv"
        ffmpeg(["-f", "concat", "-safe", "1", "-i", "clips.txt", "-c", "copy", str(joined)], work)
        spec = "loudnorm=I=-16:TP=-1.8:LRA=11"
        mix = f"volume=15dB,acompressor=threshold=0.18:ratio=2:attack=2:release=65,{spec}"
        measured = audio_stats(joined, mix)
        norm = (mix + f":measured_I={measured['input_i']}:measured_TP={measured['input_tp']}"
                f":measured_LRA={measured['input_lra']}:measured_thresh={measured['input_thresh']}"
                f":offset={measured['target_offset']}:linear=true")
        final = work / TITLE
        ffmpeg(["-i", str(joined), "-c:v", "copy", "-af", norm, "-c:a", "aac", "-ar", "48000", "-b:a", "320k",
                "-movflags", "+faststart", str(final)])
        write_subtitles(work / "main.ass", plan["shots"], plan, True)
        elapsed = 0
        picks = []
        for shot in plan["shots"]:
            fraction = {"title": 0.25, "cards": 0.76, "deductions": 0.76, "echo": 0.8, "teaser": 0.48}.get(shot["id"], 0.57)
            picks.append(round((elapsed + shot["length"] * fraction) * plan["fps"]))
            elapsed += shot["length"]
        select = "+".join(f"eq(n,{frame})" for frame in picks)
        ffmpeg(["-i", str(final), "-vf", f"select='{select}',scale=320:180,tile=4x5:padding=4:margin=4:color=0x3a2416",
                "-frames:v", "1", "-update", "1", "-q:v", "2", str(work / "contact_sheet.jpg")])
        playback = ffmpeg(["-xerror", "-i", str(final), "-map", "0:v:0", "-map", "0:a:0", "-f", "null", "-"], quiet=False)
        (work / "decode.log").write_text(playback.replace("\r", "\n"), encoding="utf-8")
        if not re.search(r"Video: h264 \(High\).*yuv420p.*1280x720.*30 fps", playback):
            raise RuntimeError("Export is not 720p30 H.264 High yuv420p.")
        if not re.search(r"Audio: aac \(LC\).*48000 Hz, stereo", playback):
            raise RuntimeError("Export is missing stereo AAC.")
        expected_frames = round(elapsed * plan["fps"])
        if int(re.findall(r"frame=\s*(\d+)", playback)[-1]) != expected_frames:
            raise RuntimeError("Export does not have exactly the planned video frames.")
        report = audio_stats(final, spec)
        loudness = float(report["input_i"])
        if not isfinite(loudness) or abs(loudness + 16) > 3:
            raise RuntimeError(f"Export loudness out of range: {loudness} LUFS.")
        if not isfinite(float(report["input_tp"])) or float(report["input_tp"]) > -1.0:
            raise RuntimeError("AAC true peak exceeds -1 dBTP.")
        (work / "metrics.json").write_text(json.dumps({
            "duration_seconds": elapsed, "frames": expected_frames, "bytes": final.stat().st_size,
            "integrated_lufs": report["input_i"], "true_peak_dbtp": report["input_tp"],
            "contact_sheet_frames": picks,
            "capture": receipt.get("movie", str(movie)),
            "opening_capture": alternate["movie"] if opening else None,
        }, indent=2) + "\n", encoding="utf-8")
        size = final.stat().st_size
        for name in (TITLE, "main.ass", "contact_sheet.jpg", "decode.log", "metrics.json"):
            (work / name).replace(OUTPUT / name)
        print(f"{OUTPUT / TITLE}: {elapsed:g}s, {size:,} bytes, {report['input_i']} LUFS, "
              f"{report['input_tp']} dBTP", flush=True)


if __name__ == "__main__":
    main()
