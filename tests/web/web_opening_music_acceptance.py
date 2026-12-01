"""Compare native WebAudio PCM before and after browser BGM across real game clicks."""
import argparse
from contextlib import contextmanager, suppress
from functools import partial
from http.server import ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
from threading import Thread

from playwright.sync_api import Error, sync_playwright

from browser_audio_pcm import AudioHandler, INSTALL
from web_audio_acceptance import errors_for, open_door, snapshot, wait_until
from web_oracle_acceptance import click


PCM_FLOOR = 10 ** (-60 / 20)
MIN_GAP_MS = 60
TITLE, SHOP = "gentle_breeze", "sheep"
BINARY = re.compile(r"/(?:opening|web)-music-[^/]+\.bin$")

@contextmanager
def server(site):
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), partial(AudioHandler, directory=site.resolve()))
    Thread(target=httpd.serve_forever, daemon=True).start()
    try:
        yield f"http://127.0.0.1:{httpd.server_port}/"
    finally:
        httpd.shutdown()
        httpd.server_close()


def mark(page, label):
    return page.evaluate("(label) => window.bgmQA.mark(label)", label)


def click_measured(page, label, name, **options):
    page.evaluate("label => window.bgmQA.label = label", label)
    try:
        click(page, name, **options)
    except Error as error:
        raise AssertionError(f"{label} could not reach {name}: {snapshot(page, name)}") from error


def recording(page):
    capture = page.evaluate("""() => {
      const {blocks,marks,starts,ramps,events,errors,context} = bgmQA;
      return {blocks,marks,starts,ramps,events,errors,rate:context.sampleRate};
    }""")
    assert not capture["errors"], capture["errors"]
    return capture


def blocks_between(capture, start, end):
    rate = capture["rate"]
    return [block for block in capture["blocks"] if start * rate <= block[0] < end * rate]


def rms_at(page, channel):
    return page.evaluate("""channel => Math.max(0, ...bgmQA.blocks.slice(-30).map(block => block[channel]))""", channel)


def wait_tone(page, channel, floor=PCM_FLOOR):
    page.wait_for_function("""([channel, floor]) => bgmQA?.blocks.slice(-30)
      .some(block => block[channel] > floor)""", arg=[channel, floor], timeout=30_000)


def silence_runs(blocks, channel, rate):
    assert blocks and all(b[0] + b[1] == n[0] for b, n in zip(blocks, blocks[1:])), "PCM probe missed frames"
    silent_frames = 0
    runs = []
    for block in blocks:
        if block[channel] <= PCM_FLOOR:
            silent_frames += block[1]
        elif silent_frames:
            runs.append(silent_frames)
            silent_frames = 0
    runs.append(silent_frames)
    return [round(frames * 1000 / rate, 1) for frames in runs if frames * 1000 / rate >= MIN_GAP_MS]


def pcm_window(capture, start, end, channel):
    """Retain the quieter repeated stamp and treat unobserved samples as silent."""
    rate = capture["rate"]
    next_frame = round(start * rate)
    stop = round(end * rate)
    blocks = [block for block in capture["blocks"] if next_frame <= block[0] < stop]
    assert blocks, "PCM probe did not sample the requested window"
    timeline = []
    repeated = 0
    missing = 0
    for raw in blocks:
        frame, count = raw[:2]
        block = [frame, min(count, stop - frame), *raw[2:]]
        if timeline and block[:2] == timeline[-1][:2]:
            repeated += 1
            if block[channel] < timeline[-1][channel]:
                timeline[-1] = block
            continue
        gap = frame - next_frame
        assert gap >= 0, "PCM probe emitted overlapping frame ranges"
        if gap:
            timeline.append([next_frame, gap] + [0] * (len(block) - 2))
            missing += gap
        timeline.append(block)
        next_frame = frame + block[1]
    if next_frame < stop:
        gap = stop - next_frame
        timeline.append([next_frame, gap] + [0] * (len(timeline[-1]) - 2))
        missing += gap
    return timeline, {"repeated_blocks": repeated, "unobserved_frames": missing}


def summarize(capture, candidate):
    marks = {stamp["label"]: stamp for stamp in capture["marks"]}
    rate = capture["rate"]
    results = {}
    for prefix in ("question", "evidence", "next_customer"):
        matching = [stamp for label, stamp in marks.items() if label.startswith(prefix + "_")]
        assert matching and all(stamp["trusted"] for stamp in matching)
        windows = sorted((stamp["time"], stamp["time"] + 2) for stamp in matching)
        grouped = []
        for start, end in windows:
            if grouped and grouped[-1][1] >= start:
                grouped[-1] = (grouped[-1][0], end)
            else:
                grouped.append((start, end))
        runs = []
        repeated = 0
        unobserved = 0
        channel = 2 if candidate else 5
        for start, end in grouped:
            blocks, coverage = pcm_window(capture, start, end, channel)
            repeated += coverage["repeated_blocks"]
            unobserved += coverage["unobserved_frames"]
            runs.extend(silence_runs(blocks, channel, rate))
        results[prefix] = {
            "probe_repeated_blocks": repeated,
            "probe_unobserved_ms": round(unobserved * 1000 / rate, 3),
            "trusted_clicks": len(matching),
            "max_ui_frame_gap_ms": round(max(stamp.get("maxFrameGap", 0) for stamp in matching), 1),
            "dropouts_at_least_60ms": len(runs),
            "longest_dropout_ms": max(runs, default=0),
            "observed_audio_seconds": round(sum(end - start for start, end in grouped), 2),
        }
    if candidate:
        stamp = marks["click_sfx"]
        sfx = next(b for b in blocks_between(capture, stamp["time"], stamp["time"] + 2) if b[6] > PCM_FLOOR)
        assert stamp["trusted"]
        results["click_sfx_render_ms"] = round((sfx[0] / rate - stamp["time"]) * 1000, 1)
        results["click_sfx_output_clock_ms"] = round(sfx[7] - stamp["wall"], 1) if sfx[7] is not None else None
    return results


def run_gameplay(page, url, candidate, result):
    page.add_init_script(INSTALL)
    open_door(page, url)
    wait_until(page, "q.music === 'ready'", timeout=45_000)
    wait_tone(page, 2 if candidate else 3)
    if candidate:
        assert rms_at(page, 3) <= PCM_FLOOR, "Godot music still plays when the browser track is available"
    if candidate:
        click_measured(page, "click_sfx", "TitleMenu_new")
    else:
        click(page, "TitleMenu_new")
    click(page, "TitleCreate")
    click(page, "CloseStoryNotes")
    wait_until(page, "q.screen === 'front' && q.world === 'ready'", timeout=60_000)
    if candidate:
        page.wait_for_function("bgmQA.starts.some(track => Math.abs(track.hertz - 331) < 12)", timeout=20_000)
    else:
        wait_until(page, "q.music_track_id === 'sheep'")
    click(page, "ReadMorningLetters")
    if snapshot(page, "FrontPrimaryPaper")["x"] < 0:
        click(page, "DrawerBookmark")
    click_measured(page, "next_customer_0", "FrontPrimaryPaper")
    wait_until(page, "q.screen === 'consultation'")
    if snapshot(page, "DismissCaseGuide")["x"] >= 0:
        click(page, "DismissCaseGuide")
    click(page, "CaseFlowPrimary")
    for index in range(3):
        click_measured(page, f"question_{index + 1}", "CaseQuestion_0")
        wait_until(page, f"q.question_round >= {index + 1}")
    click(page, "CaseFlowPrimary")
    for index, count in ((2, 1), (4, 2), (3, 3)):
        click(page, f"CaseCard_{index}", y_offset=-70)
        wait_until(page, f"q.revealed_count >= {count}")
    click(page, "CaseFlowPrimary")
    wait_until(page, "q.case_phase === 'deduction'")
    materials = page.evaluate("() => JSON.parse(magicStoreWebQA.case_materials)")
    for index, slot in enumerate(materials["slots"]):
        evidence = next(i for i, slots in enumerate(materials["evidence"]) if slot in slots)
        click(page, f"CaseEvidence_{evidence}")
        slot = f"CaseSlot_{index}"
        column = snapshot(page, "CaseNotebookSlotsScroll")
        point = snapshot(page, slot)
        if point["y"] > column["y"] + 160:
            page.mouse.move(column["x"], column["y"])
            page.mouse.wheel(0, point["y"] - column["y"])
        click_measured(page, f"evidence_attach_{index}", slot, y_offset=-25)
        answer = f"CaseSlot_{index}/CaseAnswer_0"
        page.wait_for_function("""index => {
          const q = magicStoreWebQA;
          q.sample("CaseSlot_" + index + "/CaseDropOutline");
          return q.x < 0;
        }""", arg=index, timeout=8000, polling=80)
        click(page, answer)
    click(page, "CaseFlowPrimary")
    click(page, "CaseAdvicePaper_0")
    click(page, "CaseFlowPrimary")
    wait_until(page, "q.case_phase === 'closed'")
    for _ in range(5):
        next_step = page.wait_for_function("""() => {
          const q = magicStoreWebQA;
          q.sample();
          if (q.screen === "front") return {done: true};
          for (const name of ["CloseCaseEcho", "CaseFlowPrimary"]) {
            q.sample(name);
            if (q.x >= 0 && q.y >= 0) return {x: q.x, y: q.y};
          }
          return false;
        }""", timeout=8000, polling=80).json_value()
        if next_step.get("done"):
            break
        page.mouse.click(next_step["x"], next_step["y"])
        page.wait_for_timeout(260)
    wait_until(page, "q.screen === 'front'")
    if snapshot(page, "FrontPrimaryPaper")["x"] < 0:
        click(page, "DrawerBookmark")
    click_measured(page, "next_customer_1", "FrontPrimaryPaper")
    wait_until(page, "q.screen === 'consultation'")
    page.wait_for_function("""() => {
      const {blocks, context, marks} = bgmQA;
      return blocks.at(-1)?.[0] / context.sampleRate >= marks.at(-1).time + 2.1;
    }""")
    capture = recording(page)
    result.update(summarize(capture, candidate))
    stress = page.evaluate("""() => {
      const stamp = bgmQA.mark("controlled_stall");
      const until = performance.now() + 750;
      while (performance.now() < until) { /* intentionally block the main thread */ }
      return stamp.time;
    }""")
    page.wait_for_function("""start => bgmQA.blocks.at(-1)?.[0] / bgmQA.context.sampleRate >= start + 1.3""",
                           arg=stress)
    stress_capture = recording(page)
    channel = 2 if candidate else 5
    stall, coverage = pcm_window(stress_capture, stress, stress + 1.25, channel)
    runs = silence_runs(stall, channel, stress_capture["rate"])
    result["controlled_750ms_stall"] = {"dropouts_at_least_60ms": len(runs),
                                       "longest_dropout_ms": max(runs, default=0), **coverage}
    if candidate:
        result["track_starts"] = capture["starts"]
        result["gain_ramps"] = capture["ramps"]
        result["audio_events"] = capture["events"]
        title, shop = capture["starts"]
        assert abs(title["hertz"] - 220) < 12 and abs(shop["hertz"] - 331) < 12, capture["starts"]
        assert title["loop"] and shop["loop"], capture["starts"]
        transition, coverage = pcm_window(capture, shop["when"] - 0.4, shop["when"] + 1.5, 2)
        coverage["unobserved_ms"] = round(coverage.pop("unobserved_frames") * 1000 / capture["rate"], 3)
        result["transition_coverage"] = coverage
        assert not silence_runs(transition, 2, capture["rate"]), "Audible or unobserved gap during scene change"
        for voice, target, seconds in [(title, 1, 1), (title, 0, 1.5), (shop, 1, 1.5)]:
            assert any(r["id"] == voice["gain"] and r["value"] == target
                       and abs(r["end"] - r["now"] - seconds) < 0.06 for r in capture["ramps"]), capture["ramps"]


def check_controls(page, url, result):
    page.add_init_script(INSTALL)
    open_door(page, url)
    wait_tone(page, 2)
    page.wait_for_timeout(1300)
    initial = rms_at(page, 2)
    startup = snapshot(page)["music_volume"]
    click(page, "TitleMenu_settings")
    volume = snapshot(page, "Volume_music")
    page.mouse.click(volume["x"] + 80, volume["y"])
    page.wait_for_timeout(300)
    changed_volume = snapshot(page)["music_volume"]
    changed_rms = rms_at(page, 2)
    page.keyboard.press("Home")
    page.wait_for_timeout(300)
    zero_volume = snapshot(page)["music_volume"]
    zero_rms = rms_at(page, 2)
    assert abs(changed_volume - startup) >= 0.1 and zero_volume == 0, (changed_volume, zero_volume)
    assert zero_rms <= PCM_FLOOR, zero_rms
    assert abs(changed_rms / initial - changed_volume / startup) < 0.20, (initial, changed_rms, startup)
    page.mouse.click(volume["x"], volume["y"])
    click(page, "ClosePublicSettings")
    result["volume"] = {"startup_gain": startup, "startup_rms": initial, "changed_gain": changed_volume,
                        "changed_rms": changed_rms, "muted_rms": zero_rms}
    page.evaluate("""() => {
      const button = document.createElement("button");
      button.id = "qa-fullscreen"; button.textContent = "fullscreen";
      button.style = "position:fixed;z-index:99999;top:0;left:0";
      button.onclick = () => (document.documentElement.requestFullscreen ??
        document.documentElement.webkitRequestFullscreen).call(document.documentElement);
      document.body.append(button);
    }""")
    mark(page, "before_fullscreen")
    page.locator("#qa-fullscreen").click()
    page.wait_for_function("!!(document.fullscreenElement || document.webkitFullscreenElement)")
    page.wait_for_timeout(350)
    page.evaluate("() => (document.exitFullscreen ?? document.webkitExitFullscreen).call(document)")
    page.wait_for_function("!(document.fullscreenElement || document.webkitFullscreenElement)")
    page.set_viewport_size({"width": 720, "height": 1280})
    page.wait_for_function("innerHeight > innerWidth")
    page.wait_for_timeout(350)
    page.set_viewport_size({"width": 1280, "height": 720})
    page.wait_for_function("innerWidth > innerHeight")
    end = mark(page, "after_fullscreen")
    page.wait_for_timeout(300)
    capture = recording(page)
    start = next(stamp for stamp in capture["marks"] if stamp["label"] == "before_fullscreen")
    assert not silence_runs(blocks_between(capture, start["time"], end["time"]), 2, capture["rate"])
    assert len(capture["starts"]) == 1, capture["starts"]
    result["fullscreen_portrait_landscape"] = "continuous"
    other = page.context.new_page()
    other.bring_to_front()
    try:
        page.wait_for_function("document.hidden && bgmQA.context.state === 'suspended'", timeout=2000)
        result["visibility_used_real_tab"] = True
    except Error:
        page.evaluate("""() => {
          Object.defineProperty(document, "hidden", {configurable:true, value:true});
          document.dispatchEvent(new Event("visibilitychange"));
        }""")
        page.wait_for_function("bgmQA.context.state === 'suspended'")
        result["visibility_used_real_tab"] = False
    suspended = page.evaluate("bgmQA.context.currentTime")
    other.wait_for_timeout(300)
    assert page.evaluate("bgmQA.context.currentTime") == suspended
    page.bring_to_front()
    if not result["visibility_used_real_tab"]:
        page.evaluate("""() => {
          delete document.hidden;
          document.dispatchEvent(new Event("visibilitychange"));
        }""")
    page.wait_for_function("!document.hidden && bgmQA.context.state === 'running' && bgmQA.context.currentTime > " + str(suspended))
    wait_tone(page, 2)
    assert page.evaluate("bgmQA.starts.length") == 1
    other.close()
    result["visibility_pauses_and_resumes_same_source"] = True


def check_fallback(page, url, result):
    page.add_init_script(INSTALL)
    # Match the length and magic so the response reaches decodeAudioData.
    manifest = page.request.get(url + "build-info.json").json()["opening_music"]
    title_bytes = manifest["tracks"][TITLE]["bytes"]
    page.route(BINARY, lambda route: route.fulfill(
        content_type="application/octet-stream", body=b"MSB1" + b"x" * (title_bytes - 4),
    ))
    open_door(page, url)
    wait_until(page, "q.music === 'ready' && q.music_track_id === 'gentle_breeze'")
    wait_tone(page, 3)
    assert rms_at(page, 2) <= PCM_FLOOR
    assert not recording(page)["starts"]
    result["corrupt_binary_fell_back_to_godot"] = True


def run(browser, base_url, url, folder, result):
    for label, action in [
        ("baseline", lambda page, info: run_gameplay(page, base_url, False, info)),
        ("candidate", lambda page, info: run_gameplay(page, url, True, info)),
        ("controls", lambda page, info: check_controls(page, url, info)),
        ("fallback", lambda page, info: check_fallback(page, url, info)),
    ]:
        context = browser.new_context(viewport={"width": 1280 if label in ("controls", "fallback") else 1920,
                                                "height": 720 if label in ("controls", "fallback") else 1080})
        page = context.new_page()
        errors = errors_for(page)
        report = result[label] = {}
        try:
            action(page, report)
            assert not errors, dict(errors)
            page.screenshot(path=folder / f"{label}.png", timeout=8000)
        except Exception as error:
            report["failure"] = str(error).splitlines()[0] or type(error).__name__
            report["errors"] = dict(errors)
            with suppress(Error):
                report["last_ui"] = snapshot(page)
                page.screenshot(path=folder / f"{label}-failure.png", timeout=5000)
        finally:
            context.close()
    if "failure" not in result["candidate"]:
        candidate = result["candidate"]
        for kind in ("question", "evidence", "next_customer"):
            assert not candidate[kind]["dropouts_at_least_60ms"], candidate[kind]
        assert candidate["click_sfx_render_ms"] <= 200, candidate["click_sfx_render_ms"]
        if result.get("browser") == "chrome" and candidate["click_sfx_output_clock_ms"] is not None:
            assert 0 <= candidate["click_sfx_output_clock_ms"] <= 200, candidate["click_sfx_output_clock_ms"]
    return all("failure" not in item for item in result.values() if isinstance(item, dict))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("site", type=Path)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("report", type=Path)
    parser.add_argument("--browser", choices=("chrome", "webkit"), required=True)
    parser.add_argument("--headed", action="store_true")
    args = parser.parse_args()
    args.report.mkdir(parents=True, exist_ok=False)
    result = {"browser": args.browser}
    if "fakeaudiosink:" in os.environ.get("GST_PLUGIN_FEATURE_RANK", ""):
        result["output_clock_source"] = "GStreamer fakeaudiosink"
    try:
        with server(args.site) as url, server(args.baseline) as base_url, sync_playwright() as p:
            launcher, options = (p.chromium, {
                "channel": "chrome", "args": ["--enable-unsafe-swiftshader"],
                "ignore_default_args": ["--mute-audio"],
            }) if args.browser == "chrome" else (p.webkit, {})
            with launcher.launch(headless=not args.headed, **options) as browser:
                result["version"] = browser.version
                result["passed"] = run(browser, base_url, url, args.report, result)
    except Exception as error:
        result["passed"] = False
        result["failure"] = str(error).splitlines()[0] or type(error).__name__
    finally:
        (args.report / "audio.json").write_text(json.dumps(result, indent=2), encoding="utf-8")
        print(json.dumps(result), flush=True)
    return 0 if result["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
