"""Edit the 1080p Movie Maker capture and verify the delivery with FFmpeg."""
from argparse import ArgumentParser
from array import array
from hashlib import file_digest
from math import isfinite, log10
from pathlib import Path
from statistics import median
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
TITLE = "零点杂货铺_演示_正式版_1080p.mp4"
MUSIC_ROOT = Path(r"D:\MagicStore\Cozy Tunes\Audio\Music")
ENCODE = ["-c:v", "libx264", "-profile:v", "high", "-crf", "18", "-preset", "slow", "-pix_fmt", "yuv420p",
          "-color_range", "tv", "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709"]
DELIVERY_COLOR = ("scale=out_range=tv:out_color_matrix=bt709,format=yuv420p,"
                  "setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709")


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def validate(plan, receipt):
    if plan["version"] != 1 or receipt["version"] != 1 or receipt.get("probe") or receipt.get("failures"):
        raise ValueError("Editing requires a successful non-probe capture.")
    if (plan["width"], plan["height"], plan["fps"]) != (1920, 1080, 30):
        raise ValueError("The release requires 1920x1080 at 30 fps.")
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
        edit_source = shot.get("edit_source", shot["source"])
        offset = shot.get("source_offset", 0)
        if offset < 0 or edit_source < shot["length"] * 0.5:
            raise ValueError(f"Invalid trimming parameters for {shot['id']}.")
        required = round(max(shot["source"], offset + edit_source) * plan["fps"])
        if any(type(frame) is not int for frame in (start, first, finish)):
            raise ValueError(f"Non-integer frame position for {shot['id']}.")
        if not end <= first <= start < finish or start + required > finish:
            raise ValueError(f"Invalid or too short marker for {shot['id']}.")
        end = finish
    duration = plan["duration"]
    if not 100 <= duration <= 105 or sum(shot["length"] for shot in shots) != duration:
        raise ValueError("The main timeline must match the planned 100–105 seconds.")
    for shot in shots:
        length = shot["length"]
        if not shot["picks"] or not all(0 <= pick < length for pick in shot["picks"]):
            raise ValueError(f"Invalid contact sheet timing for {shot['id']}.")
        if shot["subtitle"]:
            start, end, position = shot["subtitle_window"]
            if not 0 <= start < end <= length or end - start - 2 * plan["subtitle_fade"] < 1.8:
                raise ValueError(f"Insufficient subtitle reading time in {shot['id']}.")
            if not (0.05 <= position <= 0.33 or 0.67 <= position <= 0.95):
                raise ValueError(f"Invalid subtitle position in {shot['id']}.")
        camera = shot.get("camera")
        if camera:
            if not (1 <= camera["initial_zoom"] <= camera["zoom"] <= 1.4
                    and 0 <= camera["delay"] < length
                    and len(camera["from"]) == len(camera["to"]) == 2
                    and all(0 <= v <= 1 for v in camera["from"] + camera["to"])):
                raise ValueError(f"Invalid camera movement for {shot['id']}.")
            if camera["transition"] and camera["transition"] + plan["fade"] > camera["delay"]:
                raise ValueError(f"Camera move begins before the dissolve is finished in {shot['id']}.")
            peak_zoom_rate = 1.5 * (camera["zoom"] - camera["initial_zoom"]) / (length - camera["delay"])
            if peak_zoom_rate > 0.02:
                raise ValueError(f"Camera move exceeds 2% zoom per second in {shot['id']}.")
        detail = shot.get("detail")
        if detail:
            x, y, width, height = detail["rect"]
            if not (0 <= x < x + width <= plan["width"] and 0 <= y < y + height <= plan["height"]
                    and re.fullmatch(r"0x[0-9a-fA-F]{6}", detail["paper"])):
                raise ValueError(f"Invalid detail framing for {shot['id']}.")
    music = plan["music"]
    if not (0.8 <= music["crossfade"] <= 1.5 and 0 < music["to_day"] < music["to_night"] < duration
            and music["outro_fade"] == 2 and music["intro_fade"] > 0):
        raise ValueError("Invalid score or fade timing.")
    portrait = plan["portrait_plan"]
    if sum(row["duration"] for row in portrait["shots"]) != portrait["length"]:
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


def write_subtitles(path, shots, plan, whole_film, font_scale=1.0):
    fade = round(plan["subtitle_fade"] * 1000)
    font_size = round(52 * font_scale)
    time = 0
    events = []
    for shot in shots:
        text = shot["subtitle"]
        if text:
            start, end, position = shot["subtitle_window"]
            y = round(plan["height"] * position)
            x = plan["width"] // 2
            events.append(
                f"Dialogue: 0,{stamp(time+start)},{stamp(time+end)},"
                rf"Default,,0,0,0,,{{\an5\pos({x},{y})\fad({fade},{fade})}}{text}"
            )
        if whole_film:
            time += shot["length"]
    header = f"""[Script Info]
ScriptType: v4.00+
PlayResX: {plan['width']}
PlayResY: {plan['height']}
ScaledBorderAndShadow: yes

[V4+ Styles]
Format: Name,Fontname,Fontsize,PrimaryColour,SecondaryColour,OutlineColour,BackColour,Bold,Italic,Underline,StrikeOut,ScaleX,ScaleY,Spacing,Angle,BorderStyle,Outline,Shadow,Alignment,MarginL,MarginR,MarginV,Encoding
Style: Default,Long Cang,{font_size},&H00D0EAF6,&H00D0EAF6,&H0016243A,&H8016243A,0,0,0,0,100,100,0,0,1,2,2,5,60,60,0,1

[Events]
Format: Layer,Start,End,Style,Name,MarginL,MarginR,MarginV,Effect,Text
"""
    path.write_text(header + "\n".join(events) + "\n", encoding="utf-8")


def camera_filter(camera, length, fps, width, height):
    delay = camera["delay"]
    fraction = f"clip((on/{fps}-{delay})/{length-delay},0,1)"
    eased = f"({fraction}*{fraction}*(3-2*{fraction}))"
    start_zoom, end_zoom = camera["initial_zoom"], camera["zoom"]
    x, y = camera["from"]
    dx, dy = (end - start for start, end in zip(camera["from"], camera["to"]))
    return (
        f"zoompan=z='{start_zoom}+{end_zoom-start_zoom:.8f}*{eased}':"
        f"x='clip(iw*({x}+{dx:.8f}*{eased})-iw/zoom/2,0,iw-iw/zoom)':"
        f"y='clip(ih*({y}+{dy:.8f}*{eased})-ih/zoom/2,0,ih-ih/zoom)':"
        f"d=1:s={width}x{height}:fps={fps}"
    )


def segment(work, movie, plan, shot, span, index, previous):
    shot_id, length = shot["id"], shot["length"]
    speed = shot.get("edit_source", shot["source"]) / length
    fps = plan["fps"]
    start = span["edit_start_frame"] / fps + shot.get("source_offset", 0)
    video = [f"setpts=(PTS-STARTPTS)/{speed}", f"fps={fps}", "setsar=1"]
    fade_in, fade_out = shot.get("fade", [0, 0])
    if fade_in:
        video.append(f"fade=t=in:d={fade_in}")
    if fade_out:
        video.append(f"fade=t=out:st={length-fade_out}:d={fade_out}")
    if shot_id == "echo_night":
        video.append("drawbox=color=black:t=fill:enable='lt(t,0.4)'")
    captions = ",subtitles=caption.ass:fontsdir=fonts" if shot["subtitle"] else ""
    if captions:
        write_subtitles(work / "caption.ass", [shot], plan, False)
    camera = shot.get("camera")
    framing = camera_filter(camera, length, fps, plan["width"], plan["height"]) if camera else None
    if camera and not camera["transition"]:
        video.append(framing)
    if detail := shot.get("detail"):
        x, y, width, height = detail["rect"]
        video.extend([f"crop={width}:{height}:{x}:{y}", f"scale={plan['width']}:-2:flags=lanczos",
                      f"pad={plan['width']}:{plan['height']}:0:(oh-ih)/2:color={detail['paper']}"])
    audio = []
    remaining_speed = speed
    while remaining_speed > 2.0:
        audio.append("atempo=2")
        remaining_speed /= 2
    audio.extend([f"atempo={remaining_speed}",
                  "afade=t=in:d=0.015", f"afade=t=out:st={length-0.025}:d=0.025",
                  f"apad=whole_dur={length}"])
    options = ["-ss", f"{start:.9f}", "-i", str(movie)]
    if shot.get("crossfade_from"):
        prior, marker, prior_movie = previous
        if prior["id"] != shot["crossfade_from"]:
            raise ValueError(f"Unexpected crossfade source for {shot_id}.")
        fade = plan["fade"]
        last = (marker["edit_start_frame"] + round(prior["source"] * fps) - 1) / fps
        options.extend(["-ss", f"{last:.9f}", "-i", str(prior_movie)])
        graph = ("[0:v]" + ",".join(video)
                 + f",format=yuv444p[cover];[1:v]trim=end_frame=1,setpts=PTS-STARTPTS,fps={fps},"
                   f"setsar=1,format=yuv444p,tpad=stop_mode=clone:stop_duration={fade}[still];"
                   f"[still][cover]xfade=transition=fade:duration={fade}:offset=0{captions},{DELIVERY_COLOR}[picture]")
        options.extend(["-filter_complex_threads", "1", "-filter_complex", graph, "-map", "[picture]"])
    elif camera and camera["transition"]:
        # Start on the live wide image, then dissolve to a second framing of
        # the same ongoing action. Both sides run from the same source clock.
        fade, offset = plan["fade"], camera["transition"]
        graph = ("[0:v]" + ",".join(video)
                 + f",format=yuv444p,split[wide][reframe];[reframe]{framing},trim=start={offset},"
                   f"setpts=PTS-STARTPTS,fps={fps},format=yuv444p[detail];"
                   f"[wide][detail]xfade=transition=fade:duration={fade}:offset={offset}{captions},{DELIVERY_COLOR}[picture]")
        options.extend(["-filter_complex_threads", "2", "-filter_complex", graph, "-map", "[picture]"])
    else:
        options.extend(["-map", "0:v:0", "-vf", ",".join(video) + captions + "," + DELIVERY_COLOR])
    options.extend(["-map", "0:a:0", "-af", ",".join(audio), "-t", str(length), *ENCODE,
                    "-threads", "6", "-c:a", "pcm_s24le", "-ar", "48000", f"clip_{index:02d}.mkv"])
    ffmpeg(options, work)
    print(f"{index+1:02d} {shot_id} / {length:g}s", flush=True)


def audio_stats(path, spec):
    report = ffmpeg(["-i", str(path), "-vn", "-af", spec + ":print_format=json", "-f", "null", "-"], quiet=False)
    return json.loads(report[report.rfind("{") : report.rfind("}") + 1])


def music_sources(plan):
    catalog = read_json(ROOT / "data" / "audio.json")
    tracks = {track["id"]: track for track in catalog["tracks"]}
    paths = []
    for slot in ("night", "day"):
        track_id = plan["music"][slot]
        if catalog["slots"][slot]["track_id"] != track_id:
            raise ValueError(f"The planned {slot} score differs from the game's audio configuration.")
        track = tracks[track_id]
        path = MUSIC_ROOT / track["source_filename"]
        with path.open("rb") as stream:
            if file_digest(stream, "sha256").hexdigest() != track["source_sha256"]:
                raise ValueError(f"Original music SHA-256 does not match the game catalog: {path}")
        paths.append(path)
    return paths


def music_graph(plan):
    music = plan["music"]
    fade, first, second = (music[name] for name in ("crossfade", "to_day", "to_night"))
    total = plan["duration"]
    tail = total - second
    fade_out = music["outro_fade"]
    format_audio = "aformat=sample_rates=48000:channel_layouts=stereo"
    return (
        f"[1:a]{format_audio},asplit=2[night_open][night_close];"
        f"[night_open]atrim=end={first+fade},afade=d={music['intro_fade']}[opening];"
        f"[2:a]{format_audio},atrim=end={second-first+fade}[day];"
        f"[night_close]atrim=start={first}:end={first+tail},asetpts=PTS-STARTPTS,"
        f"afade=t=out:st={tail-fade_out}:d={fade_out}[closing];"
        f"[opening][day]acrossfade=d={fade}:c1=qsin:c2=qsin[day_mix];"
        f"[day_mix][closing]acrossfade=d={fade}:c1=qsin:c2=qsin[bed]"
    )


def window_levels(inputs, filters, stream):
    """Measure linked stereo RMS in 50 ms windows around the gameplay cues."""
    result = subprocess.run(
        [str(ENCODER), "-hide_banner", "-nostdin", "-loglevel", "error", *inputs, *filters,
         "-map", stream, "-vn", "-ar", "48000", "-ac", "2", "-f", "f32le", "-"],
        capture_output=True, check=True,
    )
    samples = array("f")
    samples.frombytes(result.stdout)
    window = 4800
    return [
        10 * log10(max(1e-12, sum(value * value for value in block) / len(block)))
        for index in range(0, len(samples), window)
        if (block := samples[index:index + window])
    ]


def effects_graph(plan, effect_levels, bed_levels):
    filters, streams, levels = [], [], {}
    total = 0
    for index, shot in enumerate(plan["shots"]):
        end = total + shot["length"]
        first, last = round(total * 20), round(end * 20)
        windows = range(first, min(last, len(effect_levels), len(bed_levels)))
        peak = max((effect_levels[window] for window in windows), default=-120)
        active = [window for window in windows if effect_levels[window] >= max(peak - 10, -62)
                  and bed_levels[window] > -55]
        gain = 0
        if active:
            relative = median(effect_levels[window] - bed_levels[window] for window in active)
            gain = shot["sfx_relative_db"] - relative
            levels[shot["id"]] = {
                "relative_db": round(relative + gain, 2),
                "applied_gain_db": round(gain, 2),
                "active_windows": len(active),
            }
        label = f"[effect{index}]"
        filters.append(f"[0:a]atrim=start={total}:end={end},asetpts=PTS-STARTPTS,"
                       f"volume={gain:.6f}dB{label}")
        streams.append(label)
        total = end
    return ";".join([*filters, "".join(streams) + f"concat=n={len(streams)}:v=0:a=1[effects]"]), levels


def export_main(work, plan, joined, final, music):
    inputs = ["-i", str(joined), "-i", str(music[0]), "-i", str(music[1])]
    bed = music_graph(plan)
    effects, levels = effects_graph(
        plan, window_levels(inputs[:2], [], "0:a:0"),
        window_levels(inputs, ["-filter_complex", bed], "[bed]"),
    )
    for shot_id in ("cards", "deductions", "echo"):
        if shot_id not in levels:
            raise RuntimeError(f"Missing an audible in-game cue in {shot_id}.")
    spec = "loudnorm=I=-16:TP=-1.8:LRA=11"
    mix = f"{bed};{effects};[bed][effects]amix=inputs=2:duration=first:normalize=0,{spec}"
    measured = ffmpeg([*inputs, "-filter_complex", mix + ":print_format=json[audio]",
                       "-map", "[audio]", "-f", "null", "-"], work, quiet=False)
    measurement = json.loads(measured[measured.rfind("{") : measured.rfind("}") + 1])
    norm = (mix + f":measured_I={measurement['input_i']}:measured_TP={measurement['input_tp']}"
            f":measured_LRA={measurement['input_lra']}:measured_thresh={measurement['input_thresh']}"
            f":offset={measurement['target_offset']}:linear=true[audio]")
    ffmpeg([*inputs, "-filter_complex", norm, "-map", "0:v:0", "-map", "[audio]",
            "-c:v", "copy", "-c:a", "aac", "-ar", "48000", "-b:a", "256k",
            "-movflags", "+faststart", str(final)], work)
    return levels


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
    music = music_sources(plan)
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
            take, marker = (opening_movie, opening[shot_id]) if shot_id in opening else (movie, markers[shot_id])
            segment(work, take, plan, shot, marker, index, previous)
            previous = shot, marker, take
        (work / "clips.txt").write_text(
            "".join(f"file clip_{index:02d}.mkv\n" for index in range(len(plan["shots"]))), encoding="ascii"
        )
        joined = work / "joined.mkv"
        ffmpeg(["-f", "concat", "-safe", "1", "-i", "clips.txt", "-c", "copy", str(joined)], work)
        final = work / TITLE
        levels = export_main(work, plan, joined, final, music)
        write_subtitles(work / "main.ass", plan["shots"], plan, True)
        elapsed = 0
        picks = []
        keyframes = {}
        for shot in plan["shots"]:
            frames = [round((elapsed + pick) * plan["fps"]) for pick in shot["picks"]]
            picks.extend(frames)
            if "keyframe" in shot:
                keyframes[shot["keyframe"] + ".jpg"] = frames[0]
            elapsed += shot["length"]
        if len(keyframes) != 6:
            raise ValueError("The delivery requires six distinct keyframes.")
        select = "+".join(f"eq(n,{frame})" for frame in picks)
        rows = (len(picks) + 3) // 4
        ffmpeg(["-i", str(final), "-vf", f"select='{select}',scale=400:225,tile=4x{rows}:padding=4:margin=4:color=0x3a2416",
                "-frames:v", "1", "-update", "1", "-q:v", "2", str(work / "contact_sheet.jpg")])
        for name, frame in keyframes.items():
            ffmpeg(["-ss", f"{frame/plan['fps']:.9f}", "-i", str(final),
                    "-frames:v", "1", "-update", "1", "-q:v", "2", str(work / name)])
        playback = ffmpeg(["-xerror", "-i", str(final), "-map", "0:v:0", "-map", "0:a:0", "-f", "null", "-"], quiet=False)
        (work / "decode.log").write_text(playback.replace("\r", "\n"), encoding="utf-8")
        if not re.search(r"Video: h264 \(High\).*yuv420p.*1920x1080.*30 fps", playback):
            raise RuntimeError("Export is not 1080p30 H.264 High yuv420p.")
        if not re.search(r"Audio: aac \(LC\).*48000 Hz, stereo", playback):
            raise RuntimeError("Export is missing stereo AAC.")
        expected_frames = round(elapsed * plan["fps"])
        if int(re.findall(r"frame=\s*(\d+)", playback)[-1]) != expected_frames:
            raise RuntimeError("Export does not have exactly the planned video frames.")
        report = audio_stats(final, "loudnorm=I=-16:TP=-1.8:LRA=11")
        loudness = float(report["input_i"])
        if not isfinite(loudness) or abs(loudness + 16) > 1:
            raise RuntimeError(f"Export loudness out of range: {loudness} LUFS.")
        if not isfinite(float(report["input_tp"])) or float(report["input_tp"]) > -1.0:
            raise RuntimeError("AAC true peak exceeds -1 dBTP.")
        (work / "metrics.json").write_text(json.dumps({
            "duration_seconds": elapsed, "frames": expected_frames, "bytes": final.stat().st_size,
            "integrated_lufs": report["input_i"], "true_peak_dbtp": report["input_tp"],
            "contact_sheet_frames": picks,
            "keyframes": keyframes,
            "sfx_relative_to_music": levels,
            "capture": receipt.get("movie", str(movie)),
            "opening_capture": alternate["movie"] if opening else None,
        }, indent=2) + "\n", encoding="utf-8")
        size = final.stat().st_size
        for name in (TITLE, "main.ass", "contact_sheet.jpg", "decode.log", "metrics.json", *keyframes):
            (work / name).replace(OUTPUT / name)
        print(f"{OUTPUT / TITLE}: {elapsed:g}s, {size:,} bytes, {report['input_i']} LUFS, "
              f"{report['input_tp']} dBTP", flush=True)


if __name__ == "__main__":
    main()
