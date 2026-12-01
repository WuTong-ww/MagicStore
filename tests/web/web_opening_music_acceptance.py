"""Measure click-to-audio and the opening track handoff with native Web Audio."""
import argparse
from contextlib import suppress
from functools import partial
from http.server import ThreadingHTTPServer
import json
from math import log10
import os
from pathlib import Path
import re
from threading import Thread

from playwright.sync_api import Error as PlaywrightError, TimeoutError, sync_playwright

from web_audio_acceptance import QuietHandler, errors_for, snapshot, wait_until


AUDIBLE_RMS = 10 ** (-60 / 20)
CLICK_RENDER_BUDGET_MS = 500
GAP_BUDGET_MS = 60
SAME_TRACK_OVERLAP_BUDGET_MS = 1500
TITLE_TRACK = "gentle_breeze"
METER_MODULE = "/__opening-audio-meter.js"
METER_FILE = Path(__file__).with_name("opening_audio_meter.js")
MUSIC_PACK = re.compile(r"/music-[0-9a-f]+\.pck$")

INSTALL_METER = """
(() => {
  const contextName = window.AudioContext ? "AudioContext" : "webkitAudioContext";
  const NativeContext = window[contextName];
  const report = window.openingAudioMeter = { contexts: [], blocks: [], errors: [], timings: {} };
  if (!NativeContext) return;
  const nativeConnect = AudioNode.prototype.connect;
  const tapsByContext = new WeakMap();

  window[contextName] = new Proxy(NativeContext, {
    construct(target, args, newTarget) {
      const context = Reflect.construct(target, args, newTarget);
      const taps = { context, sources: new Map(), meter: null };
      tapsByContext.set(context, taps);
      report.contexts.push(taps);
      function stamp(name) {
        if (!report.click || name in report.timings) return;
        report.timings[name] = {
          wall: performance.now() - report.click.at,
          render: (context.currentTime - report.click.frame / context.sampleRate) * 1000,
        };
      }

      context.addEventListener("statechange", () => {
        if (context.state === "running") stamp("context_running");
      });
      for (const [method, started, finished] of [
        ["resume", "resume_called", "resume_resolved"],
        ["decodeAudioData", "decode_called", "decode_resolved"],
      ]) {
        const original = context[method];
        context[method] = function(...args) {
          stamp(started);
          const result = original.apply(this, args);
          result?.then(() => stamp(finished), () => {});
          return result;
        };
      }
      const createBufferSource = context.createBufferSource;
      context.createBufferSource = function(...args) {
        const node = createBufferSource.apply(this, args);
        const start = node.start;
        node.start = function(...startArgs) {
          const result = start.apply(this, startArgs);
          stamp("first_buffer_scheduled");
          return result;
        };
        return node;
      };

      if (!context.audioWorklet) {
        report.errors.push("This browser does not expose AudioWorklet");
        return context;
      }
      context.audioWorklet.addModule("/__opening-audio-meter.js").then(() => {
        const meter = new AudioWorkletNode(context, "opening-audio-meter", {
          numberOfInputs: 2, numberOfOutputs: 1, outputChannelCount: [1],
        });
        meter.port.onmessage = ({data}) => {
          stamp("first_meter_delivery");
          const observedAt = performance.now();
          const output = context.getOutputTimestamp?.();
          for (const block of data) {
            const outputAt = output?.performanceTime > 0 && output.contextTime > 0
              ? output.performanceTime + (block[0] / context.sampleRate - output.contextTime) * 1000
              : null;
            report.blocks.push([...block, observedAt, outputAt]);
          }
        };
        nativeConnect.call(meter, context.destination);
        taps.meter = meter;
        for (const [source, [output, input]] of taps.sources) {
          nativeConnect.call(source, meter, output, input);
        }
      }).catch(error => report.errors.push(String(error)));
      return context;
    },
  });

  AudioNode.prototype.connect = function(destination, ...args) {
    const result = nativeConnect.call(this, destination, ...args);
    const taps = tapsByContext.get(this.context);
    if (!taps || destination !== this.context.destination || taps.sources.has(this)) return result;
    let input;
    if (this instanceof GainNode) input = 0;
    else if (this instanceof AudioWorkletNode || this instanceof ScriptProcessorNode) input = 1;
    else return result;
    const output = args[0] ?? 0;
    taps.sources.set(this, [output, input]);
    if (taps.meter) nativeConnect.call(this, taps.meter, output, input);
    return result;
  };

  document.addEventListener("click", event => {
    if (event.target.id !== "open-door") return;
    const context = report.contexts[0]?.context;
    report.click = {
      at: performance.now(),
      frame: (context?.currentTime ?? 0) * (context?.sampleRate ?? 0),
      trusted: event.isTrusted,
    };
  }, { capture: true });
})();
"""


class AudioHandler(QuietHandler):
    def do_GET(self):
        if self.path != METER_MODULE:
            return super().do_GET()
        source = METER_FILE.read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", "text/javascript")
        self.send_header("Content-Length", str(len(source)))
        self.end_headers()
        self.wfile.write(source)


def longest_run(blocks, matches):
    start = best_start = best_end = duration = best_duration = 0
    for index, block in enumerate(blocks):
        if not matches(block):
            start = index + 1
            duration = 0
            continue
        duration += block[1]
        if duration > best_duration:
            best_start = start
            best_end = index + 1
            best_duration = duration
    return blocks[best_start:best_end]


def duration_ms(blocks, sample_rate):
    return round(sum(block[1] for block in blocks) * 1000 / sample_rate, 1)


def peak_dbfs(blocks, channel):
    peak = max(block[channel] for block in blocks)
    return round(20 * log10(peak), 1) if peak > 0 else None


def gap_summary(blocks, channel, click_frame, sample_rate):
    gap = longest_run(blocks, lambda block: block[channel] <= AUDIBLE_RMS)
    if not gap:
        return None
    return {
        "start_render_ms": round((gap[0][0] - click_frame) * 1000 / sample_rate, 1),
        "duration_ms": duration_ms(gap, sample_rate),
        "shell_peak_dbfs": peak_dbfs(gap, 2),
        "godot_peak_dbfs": peak_dbfs(gap, 3),
        "both_quiet_ms": duration_ms(
            [block for block in gap if max(block[2:4]) <= AUDIBLE_RMS], sample_rate,
        ),
    }


def format_timings(timings):
    return {
        event: {f"{clock}_ms": round(value, 1) for clock, value in point.items()}
        for event, point in timings.items()
    }


def summarize_audio(measurement):
    blocks = measurement["blocks"]
    click = measurement["click"]
    sample_rate = measurement["sampleRate"]
    assert all(next_block[0] == block[0] + block[1]
               for block, next_block in zip(blocks, blocks[1:])), "AudioWorklet missed render blocks"
    first_shell = next(i for i, block in enumerate(blocks) if block[2] > AUDIBLE_RMS)
    first_godot = next(i for i, block in enumerate(blocks) if block[3] > AUDIBLE_RMS)
    last_shell = max(i for i, block in enumerate(blocks) if block[2] > AUDIBLE_RMS)
    assert first_shell < first_godot, "Godot produced audio before the shell"
    assert last_shell < len(blocks) - 1, "The shell never faded out"
    transition = blocks[first_shell:]
    first = transition[0]
    click_frame = click["frame"]
    handoff_start = min(first_godot, last_shell + 1)
    handoff_end = max(first_godot, last_shell + 1)
    def overlap(block):
        return min(block[2:4]) > AUDIBLE_RMS

    mixed_phases = {
        "before_handoff": blocks[first_shell:handoff_start],
        "handoff": blocks[handoff_start:handoff_end],
        "after_handoff": blocks[handoff_end:],
    }
    mixed_gap = gap_summary(transition, 4, click_frame, sample_rate)
    return {
        "click_to_shell_audio_ms": round(first[5] - click["at"], 1),
        "click_to_shell_render_ms": round((first[0] - click["frame"]) * 1000 / sample_rate, 1),
        "click_to_shell_output_clock_ms": round(first[6] - click["at"], 1) if first[6] is not None else None,
        "click_to_godot_render_ms": round((blocks[first_godot][0] - click_frame) * 1000 / sample_rate, 1),
        "last_shell_render_ms": round((blocks[last_shell][0] - click_frame) * 1000 / sample_rate, 1),
        "longest_mixed_gap_ms_below_minus_60_dbfs": (mixed_gap or {}).get("duration_ms", 0.0),
        "longest_overlap_ms_above_minus_60_dbfs": duration_ms(longest_run(transition, overlap), sample_rate),
        "total_overlap_ms_above_minus_60_dbfs": duration_ms([b for b in transition if overlap(b)], sample_rate),
        "shell_peak_rms_dbfs": peak_dbfs(transition, 2),
        "godot_peak_rms_dbfs": peak_dbfs(transition, 3),
        "mixed_gaps": {
            phase: gap_summary(phase_blocks, 4, click_frame, sample_rate)
            for phase, phase_blocks in mixed_phases.items()
        },
        "source_gaps": {
            "shell": gap_summary(blocks[first_shell:last_shell + 1], 2, click_frame, sample_rate),
            "godot": gap_summary(blocks[first_godot:], 3, click_frame, sample_rate),
        },
        "timings_since_click": format_timings(measurement["timings"]),
        "post_handoff_godot_only_ms": round((blocks[-1][0] - blocks[last_shell][0]) * 1000 / sample_rate, 1),
        "render_quantum_ms": round(first[1] * 1000 / sample_rate, 2),
        "measured_render_blocks": len(transition),
    }


def measure_handoff(page, url, output, pack_metadata, steps):
    pending_packs = []
    pack_held = True

    def defer_music_pack(route):
        if pack_held:
            pending_packs.append(route)
        else:
            route.continue_()

    page.route(MUSIC_PACK, defer_music_pack)
    page.add_init_script(INSTALL_METER)
    page.goto(url, wait_until="commit", timeout=90_000)
    page.wait_for_function("""() => {
      const door = document.getElementById('open-door');
      return door?.dataset.ready && !door.disabled && door.textContent === door.dataset.ready;
    }""", timeout=120_000)
    steps["native_web_audio"] = page.evaluate("""() => ({
      audio_context: typeof (window.AudioContext || window.webkitAudioContext),
      audio_node: typeof window.AudioNode,
      audio_worklet_node: typeof window.AudioWorkletNode,
    })""")
    if steps["native_web_audio"]["audio_context"] != "function":
        page.unroute(MUSIC_PACK, defer_music_pack)
        for route in pending_packs:
            route.continue_()
        page.locator("#open-door").click(timeout=20_000, no_wait_after=True)
        page.locator("#loading").wait_for(state="detached", timeout=20_000)
        steps["title_revealed_without_web_audio"] = True
        steps["godot_audio_context_without_web_audio"] = snapshot(page)["audio_context"]
        raise AssertionError("This browser build lacks native AudioContext; audio timing is unverified")

    page.wait_for_function("""() => {
      const probe = window.openingAudioMeter;
      return probe.errors.length || probe.contexts.some(taps => taps.meter);
    }""", timeout=20_000)
    before = page.evaluate("""() => {
      const report = window.openingAudioMeter;
      return {
        errors: report.errors,
        contexts: report.contexts.map(taps => taps.context.state),
        peak: Math.max(0, ...report.blocks.map(block => block[4])),
      };
    }""")
    assert not before["errors"], before["errors"]
    assert len(before["contexts"]) == 1 and before["contexts"][0] in {'suspended', 'interrupted'}, before
    assert before["peak"] <= AUDIBLE_RMS, "Opening music was audible before the click"
    steps["pre_click_audio_context"] = before["contexts"][0]
    page.locator("#open-door").click(timeout=20_000, no_wait_after=True)
    try:
        page.wait_for_function(
            "(threshold) => window.openingAudioMeter.blocks.some(block => block[2] > threshold)",
            arg=AUDIBLE_RMS, timeout=4000,
        )
    except TimeoutError as error:
        raise AssertionError("No audible shell music while the Godot music pack was held") from error
    assert not page.evaluate(
        "(threshold) => window.openingAudioMeter.blocks.some(block => block[3] > threshold)",
        AUDIBLE_RMS,
    ), "Godot produced audio while the music pack was held"

    shell = page.evaluate("""({ threshold, clip }) => {
      const meter = window.openingAudioMeter;
      const first = meter.blocks.find(block => block[2] > threshold);
      const resource = clip ? performance.getEntriesByName(new URL(clip, location.href).href).at(-1) : null;
      return { trusted: meter.click.trusted, observedMs: first[5] - meter.click.at,
               downloadFinishedBeforeClick: resource ? resource.responseEnd <= meter.click.at : null };
    }""", {"threshold": AUDIBLE_RMS, "clip": (pack_metadata or {}).get("file")})
    steps.update({
        "shell_audible_while_music_pack_held": True,
        "trusted_click": shell["trusted"],
        "clip_download_finished_before_click": shell["downloadFinishedBeforeClick"],
        "click_to_shell_audio_ms": round(shell["observedMs"], 1),
    })
    assert shell["trusted"], "The browser didn't receive a trusted click"
    assert pack_metadata and pack_metadata["track_id"] == TITLE_TRACK, pack_metadata
    steps["shell_track_id"] = pack_metadata["track_id"]

    # Make a zero-position replay distinguishable from handing off the current time.
    page.evaluate("""() => {
      const report = window.openingAudioMeter;
      report.godotTracks = new Set();
      report.trackPoll = setInterval(() => {
        const q = window.magicStoreWebQA;
        q.sample();
        if (q.music_track_id) report.godotTracks.add(q.music_track_id);
      }, 50);
    }""")
    page.wait_for_timeout(850)
    assert pending_packs, "Music pack wasn't requested while opening shell was audible"
    pack_held = False
    for route in pending_packs:
        route.continue_()

    wait_until(page, "q.music === 'ready' && q.music_track_id && q.music_position > 0", timeout=20_000)
    entering = snapshot(page)
    steps.update({
        "godot_track_id": entering["music_track_id"],
        "first_observed_godot_position_s": round(entering["music_position"], 3),
    })
    assert entering["music_track_id"] == TITLE_TRACK, entering
    assert entering["music_position"] >= 0.55, "Godot restarted the opening track from the beginning"
    page.wait_for_function("""threshold => {
      const { blocks, contexts } = window.openingAudioMeter;
      const last = blocks.at(-1);
      const lastShell = blocks.findLast(block => block[2] > threshold);
      return last && lastShell && last[3] > threshold &&
        last[0] - lastShell[0] > 0.35 * contexts[0].context.sampleRate;
    }""", arg=AUDIBLE_RMS, timeout=8000)
    measurement = page.evaluate("""() => {
      const { blocks, click, contexts, errors, timings, godotTracks, trackPoll } = window.openingAudioMeter;
      clearInterval(trackPoll);
      return { blocks, click, errors, timings, godotTracks: [...godotTracks], sampleRate: contexts[0].context.sampleRate };
    }""")
    assert not measurement["errors"], measurement["errors"]
    steps.update(summarize_audio(measurement))
    final = snapshot(page)
    steps["end_godot_position_s"] = round(final["music_position"], 3)
    steps["observed_godot_track_ids"] = measurement["godotTracks"]
    steps["different_tracks"] = any(
        track_id != TITLE_TRACK for track_id in [entering["music_track_id"], final["music_track_id"]]
        + measurement["godotTracks"]
    )
    # The four-second fixture can loop during the handoff.
    page.wait_for_function("""({ track, position }) => {
      const q = window.magicStoreWebQA;
      q.sample();
      return q.music_track_id === track && Math.abs(q.music_position - position) > 0.075;
    }""", arg={"track": TITLE_TRACK, "position": final["music_position"]}, timeout=2000)
    steps["godot_playback_advances_after_handoff"] = True
    assert not steps["different_tracks"], final
    # The output timestamp also measures the device's resume and buffer latency.
    # Report it alongside the render timeline used to check the opening graph.
    click_to_render = steps["click_to_shell_render_ms"]
    # Gate the interval covered by the opening source. Continue reporting the
    # Godot-only interval separately so stream underruns after handoff are visible.
    gap = max((steps["mixed_gaps"][phase] or {}).get("duration_ms", 0.0)
              for phase in ("before_handoff", "handoff"))
    steps["longest_gap_while_opening_source_active_ms"] = gap
    overlap = steps["longest_overlap_ms_above_minus_60_dbfs"]
    failures = []
    if not 0 <= click_to_render <= CLICK_RENDER_BUDGET_MS:
        failures.append(f"click to render {click_to_render} ms exceeds budget {CLICK_RENDER_BUDGET_MS} ms")
    if gap > GAP_BUDGET_MS:
        failures.append(f"opening source interval gap {gap} ms exceeds budget {GAP_BUDGET_MS} ms")
    if overlap > SAME_TRACK_OVERLAP_BUDGET_MS:
        failures.append(f"same-track overlap {overlap} ms exceeds budget {SAME_TRACK_OVERLAP_BUDGET_MS} ms")
    assert not failures, ", ".join(failures)
    page.screenshot(path=output / "title.png", timeout=5000)


def run_browser(browser, url, output, pack_metadata):
    output.mkdir()
    result = {"version": browser.version, "steps": {}}
    page = browser.new_page(viewport={"width": 1280, "height": 720})
    errors = errors_for(page)
    try:
        measure_handoff(page, url, output, pack_metadata, result["steps"])
        assert not errors, dict(errors)
        result["passed"] = True
    except Exception as error:
        result["passed"] = False
        result["failure"] = str(error).splitlines()[0]
        result["errors"] = dict(errors)
        with suppress(PlaywrightError):
            timings = page.evaluate("window.openingAudioMeter?.timings") or {}
            result["steps"].setdefault("timings_since_click", format_timings(timings))
            result["last_godot_sample"] = snapshot(page)
        with suppress(PlaywrightError):
            page.screenshot(path=output / "failure.png", timeout=5000)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("site", type=Path)
    parser.add_argument("report", type=Path)
    parser.add_argument("--browser", action="append", choices=("chrome", "webkit"))
    parser.add_argument("--headed", action="store_true", help="show the browser, for example under Xvfb")
    args = parser.parse_args()
    args.report.mkdir(parents=True, exist_ok=False)
    build_info = json.loads((args.site / "build-info.json").read_text(encoding="utf-8"))
    server = ThreadingHTTPServer(("127.0.0.1", 0), partial(AudioHandler, directory=args.site.resolve()))
    Thread(target=server.serve_forever, daemon=True).start()
    reports = {}
    try:
        with sync_playwright() as playwright:
            for name in args.browser or ("chrome", "webkit"):
                launcher, options = ((playwright.chromium, {
                    "channel": "chrome",
                    "args": ["--enable-unsafe-swiftshader"],
                    "ignore_default_args": ["--mute-audio"],
                }) if name == "chrome" else (playwright.webkit, {}))
                try:
                    with launcher.launch(headless=not args.headed, **options) as browser:
                        reports[name] = run_browser(
                            browser, f"http://127.0.0.1:{server.server_port}/",
                            args.report / name, build_info.get("opening_music"),
                        )
                except PlaywrightError as error:
                    reports[name] = {"passed": False, "failure": str(error).splitlines()[0]}
                if name == "webkit" and "fakeaudiosink:" in os.environ.get("GST_PLUGIN_FEATURE_RANK", ""):
                    reports[name].get("steps", {})["output_clock_source"] = "GStreamer fakeaudiosink"
                print(name, json.dumps(reports[name], ensure_ascii=False), flush=True)
                (args.report / "audio.json").write_text(
                    json.dumps(reports, ensure_ascii=False, indent=2), encoding="utf-8",
                )
    finally:
        server.shutdown()
        server.server_close()
    return 0 if all(item["passed"] for item in reports.values()) else 1


if __name__ == "__main__":
    raise SystemExit(main())
