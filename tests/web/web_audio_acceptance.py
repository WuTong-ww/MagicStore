"""Browser acceptance for the preview audio hooks and delayed resource packs."""
import argparse
from collections import Counter
from contextlib import suppress
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import re
from threading import Thread
from time import monotonic

from playwright.sync_api import Error as PlaywrightError, sync_playwright

from browser_audio_pcm import AudioHandler, INSTALL


SAMPLE = """
(name) => {
  const qa = window.magicStoreWebQA;
  if (!qa) return null;
  if (name) qa.sample(name); else qa.sample();
  const {x,y,screen,world,oracle,music,pending_pack,question_round,revealed_count,case_phase,
   audio_context,music_peak_db,sfx_peak_db,music_track_id,music_position,music_volume,sfx_volume} = qa;
  return {x,y,screen,world,oracle,music,pending_pack,question_round,revealed_count,case_phase,
   audio_context,music_peak_db,sfx_peak_db,music_track_id,music_position,music_volume,sfx_volume};
}
"""


class QuietHandler(SimpleHTTPRequestHandler):
    def log_message(self, *_args):
        pass


def snapshot(page, name=None):
    return page.evaluate(SAMPLE, name)


def wait_until(page, condition, timeout=20_000):
    page.wait_for_function(f"""() => {{
      const q = window.magicStoreWebQA;
      if (!q) return false;
      q.sample();
      return {condition};
    }}""", timeout=timeout, polling=50)


def click(page, name, *, x_offset=0, y_offset=0, timeout=15_000):
    try:
        page.wait_for_function("""name => {
          const q=window.magicStoreWebQA;
          if (!q) return false;
          q.sample(name);
          return q.x>=0 && q.y>=0;
        }""", arg=name, timeout=timeout, polling=80)
    except Exception as error:
        raise RuntimeError(f"Control unavailable: {name}") from error
    target = snapshot(page, name)
    page.mouse.click(target["x"] + x_offset, target["y"] + y_offset)


def enter_game(page):
    # Godot starts in the same document. Its first frame dismisses the cover.
    page.locator("#open-door").click(timeout=90_000, no_wait_after=True)
    page.wait_for_function(
        "() => Boolean(window.magicStoreWebQA) && !document.getElementById('loading')",
        polling=450,
        timeout=90_000,
    )


def open_door(page, url):
    page.goto(url, wait_until="commit", timeout=90_000)
    enter_game(page)


def errors_for(page):
    errors = Counter()
    page.on("pageerror", lambda error: errors.update([str(error).splitlines()[0][:250]]))
    page.on("console", lambda msg: errors.update([msg.text.splitlines()[0][:250]])
            if msg.type == "error" and "Failed to load resource" not in msg.text else None)
    return errors


def assert_sfx(page, action):
    page.evaluate("""() => {
      window.sampledSfx = -200;
      const q = window.magicStoreWebQA;
      const start=performance.now();
      function sample(t) {
        q.sample();
        window.sampledSfx=Math.max(window.sampledSfx,q.sfx_peak_db);
        if (t-start < 1500) requestAnimationFrame(sample);
      }
      requestAnimationFrame(sample);
    }""")
    page.evaluate("""() => {
      if (window.bgmQA) window.testSfxStart = bgmQA.blocks.length;
    }""")
    action()
    return page.wait_for_function("""() => {
      const rms = Math.max(0, ...(window.bgmQA?.blocks.slice(window.testSfxStart).map(block => block[6]) ?? []));
      const pcmDb = rms > 0 ? 20 * Math.log10(rms) : -200;
      const peak = Math.max(window.sampledSfx, pcmDb);
      return peak > -60 ? peak : false;
    }""", timeout=3000).json_value()


def audio_gameplay(page, result):
    result["steps"]["button_sfx_db"] = assert_sfx(page, lambda: click(page, "TitleMenu_new"))
    click(page, "TitleCreate")
    click(page, "CloseStoryNotes", timeout=90_000)
    wait_until(page, "q.screen === 'front' && q.music_track_id === 'sheep'")
    first = snapshot(page)
    click(page, "ReadMorningLetters")
    wait_until(page, "q.screen === 'front'")
    for page_name in ("exterior", "inventory", "workshop", "market", "gathering", "front"):
        click(page, "Navigate_" + page_name)
        wait_until(page, f"q.screen === '{page_name}'")
    result["steps"]["visited_screens"] = ["exterior","inventory","workshop","market","gathering","front"]
    wait_until(page, "q.music_track_id === 'sheep' && q.music_peak_db > -60")
    page.evaluate("""() => {
      window.musicDuringEntry=[];
      const q=window.magicStoreWebQA;
      window.recordMusicEntry=setInterval(() => {
        q.sample();
        window.musicDuringEntry.push([q.music_track_id,q.music_peak_db]);
      },50);
    }""")
    click(page, "DrawerBookmark")
    click(page, "DrawerBookmark")
    if snapshot(page, "FrontPrimaryPaper")["x"] < 0:
        click(page, "DrawerBookmark")
    click(page, "FrontPrimaryPaper")
    wait_until(page, "q.screen === 'consultation' && q.music_track_id === 'sheep'")
    result["steps"]["visited_screens"].append("consultation")
    assert snapshot(page)["music_peak_db"] > -60
    samples = page.evaluate("() => {clearInterval(window.recordMusicEntry); return window.musicDuringEntry;}")
    assert first["music_track_id"] == "sheep" and samples
    assert all(track == "sheep" and peak > -60 for track, peak in samples), samples
    result["steps"]["continuous_music_samples"] = len(samples)
    if snapshot(page, "DismissCaseGuide")["x"] >= 0:
        click(page, "DismissCaseGuide")
    click(page, "CaseFlowPrimary")
    for round_number in range(1, 4):
        click(page, "CaseQuestion_0")
        wait_until(page, f"q.question_round >= {round_number}")
    click(page, "CaseFlowPrimary")
    result["steps"]["flip_sfx_db"] = assert_sfx(page, lambda: click(page,"CaseCard_2", y_offset=-70))
    wait_until(page, "q.revealed_count > 0")
    for index, count in ((4,2),(3,3)):
        click(page, f"CaseCard_{index}", y_offset=-70)
        wait_until(page, f"q.revealed_count >= {count}")
    click(page, "CaseFlowPrimary")
    wait_until(page, "q.case_phase === 'deduction'")
    materials = page.evaluate("() => {const q=window.magicStoreWebQA; q.sample(); return JSON.parse(q.case_materials);}")
    for index, slot in enumerate(materials["slots"]):
        target = f"CaseSlot_{index}"
        if index == len(materials["slots"]) - 1:
            # The notebook keeps its scroll position when selecting evidence.
            pane = snapshot(page, "CaseNotebookSlotsScroll")
            prior = snapshot(page, target)
            assert pane["x"] >= 0 and prior["x"] >= 0
            page.mouse.move(pane["x"], pane["y"])
            page.mouse.wheel(0, page.viewport_size["height"])
            page.wait_for_function("""([name, oldY]) => {
                const q = window.magicStoreWebQA;
                q.sample(name);
                return q.x >= 0 && q.y < oldY && q.y - 25 >= 0 && q.y - 25 < window.innerHeight;
            }""", arg=[target, prior["y"]], polling=80, timeout=5000)
        evidence = next(i for i, slots in enumerate(materials["evidence"]) if slot in slots)
        click(page, f"CaseEvidence_{evidence}")
        click(page, target, y_offset=-25)
        choose = lambda: click(page, f"{target}/CaseAnswer_0")
        if index == 0:
            result["steps"]["stamp_sfx_db"] = assert_sfx(page, choose)
        else:
            choose()
    click(page, "CaseFlowPrimary")
    click(page, "CaseAdvicePaper_0")
    click(page, "CaseFlowPrimary")
    wait_until(page, "q.case_phase === 'closed'")
    result["steps"]["case_closed_with_mouse"] = True


def wait_for_saved_visit(page, database):
    # Poll the committed primary save in IDBFS, outside Godot's in-memory filesystem.
    read_visit = """database => new Promise((resolve, reject) => {
      const open = indexedDB.open(database);
      open.onupgradeneeded = () => open.transaction.abort();
      open.onerror = () => {
        if (open.error.name === 'AbortError') resolve(false);
        else reject(open.error);
      };
      open.onsuccess = () => {
        const db = open.result;
        const prefix = database + '/saves/';
        const range = IDBKeyRange.bound(prefix + 'save_', prefix + 'save_\uffff');
        const transaction = db.transaction('FILE_DATA');
        const request = transaction.objectStore('FILE_DATA').openCursor(range);
        let saved = false;
        request.onsuccess = () => {
          const file = request.result;
          if (!file) return;
          if (file.value.contents && file.key.endsWith('.json')) {
            try {
              const envelope = JSON.parse(new TextDecoder().decode(file.value.contents));
              const save = JSON.parse(envelope.payload);
              saved = file.key === prefix + save.save_id + '.json' &&
                      Boolean(save.active_visit_id && save.divination.cases[save.active_visit_id]);
            } catch (error) {
              if (!(error instanceof SyntaxError)) reject(error);
            }
          }
          if (!saved) file.continue();
        };
        transaction.oncomplete = () => { db.close(); resolve(saved); };
        transaction.onerror = () => { db.close(); reject(transaction.error); };
      };
    })"""
    deadline = monotonic() + 45
    while monotonic() < deadline:
        if page.evaluate(read_visit, database):
            return
        page.wait_for_timeout(250)
    raise AssertionError("The first visit never reached the primary save in IndexedDB")


def settings_roundtrip(page, url, database, output, name, result):
    click(page,"TitleMenu_settings")
    initial = snapshot(page)
    click(page,"Volume_music",x_offset=-115)
    click(page,"Volume_ui",x_offset=75)
    changed = snapshot(page)
    assert abs(changed["music_volume"]-initial["music_volume"])>0.05
    assert abs(changed["sfx_volume"]-initial["sfx_volume"])>0.05
    result["steps"]["changed_volume"] = [changed["music_volume"],changed["sfx_volume"]]
    click(page,"ClosePublicSettings")
    click(page,"TitleMenu_new")
    click(page,"TitleCreate")
    click(page,"CloseStoryNotes",timeout=90_000)
    click(page, "ReadMorningLetters")
    page.wait_for_function("""() => {
      const q = window.magicStoreWebQA;
      q.sample('ReadMorningLetters');
      return q.width === 0 || (q.width === undefined && q.x < 0);
    }""")
    if snapshot(page, "FrontPrimaryPaper")["x"] < 0:
        click(page, "DrawerBookmark")
    click(page, "FrontPrimaryPaper")
    wait_until(page, "q.screen === 'consultation' && q.case_phase === 'questions' && q.question_round === 0", timeout=90_000)
    wait_for_saved_visit(page, database)
    result["steps"]["first_visit_saved_to_indexeddb"] = True

    context = page.context
    page.close()
    reopened = context.new_page()
    open_door(reopened, url)
    click(reopened, "TitleMenu_continue", timeout=90_000)
    click(reopened, "LoadSelectedSave")
    reopened.wait_for_function("""() => {
      const q = window.magicStoreWebQA;
      q.sample('TitleMenu_new');
      return q.screen === 'consultation' && q.case_phase === 'questions' && q.question_round === 0 && q.x < 0;
    }""", timeout=90_000, polling=250)
    result["steps"]["first_visit_restored_after_closing_tab"] = True
    reopened.screenshot(path=output / f"{name}-resumed-first-visit.png")
    persisted = snapshot(reopened)
    for key in ("music_volume","sfx_volume"):
        assert abs(persisted[key] - changed[key]) < 0.001, f"{key} did not persist"
    result["steps"]["restored_volume"] = [persisted["music_volume"], persisted["sfx_volume"]]
    result["steps"]["volume_survives_loading_save"] = True


def run_engine(engine, options, url, database, output, name, title_only):
    browser = engine.launch(**options)
    context = browser.new_context(viewport={"width":1920,"height":1080})
    result = {"version":browser.version, "steps":{}}
    # This suite targets the legacy PCK and mixer recovery path.
    # The sibling browser suite measures the browser music graph directly.
    shell_music = re.compile(r"/(?:opening|web)-music-[^/]+\.bin$")
    context.route(shell_music, lambda route: route.fulfill(status=404))
    page = context.new_page()
    errors = errors_for(page)
    if not title_only:
        page.add_init_script(INSTALL)
    page.goto(url, wait_until="commit", timeout=90_000)
    page.wait_for_function("Boolean(window.MagicStoreBoot)", timeout=90_000)
    page.evaluate("""
      () => {
        const firstFrame = window.MagicStoreBoot.firstFrame;
        window.MagicStoreBoot.firstFrame = () => {
          performance.mark('test-first-game-frame');
          firstFrame();
        };
        document.getElementById('open-door').addEventListener('click', () =>
          performance.mark('test-door-click'), {once:true, capture:true});
        const observer = new MutationObserver(() => {
          if (document.getElementById('loading')) return;
          performance.mark('test-loading-removed');
          observer.disconnect();
        });
        observer.observe(document.getElementById('loading').parentNode, {childList:true});
      }
    """)
    try:
        page.wait_for_function("""() => {
          const door = document.getElementById('open-door');
          return door.dataset.ready && !door.disabled && door.textContent === door.dataset.ready;
        }""", timeout=120_000)
        assert snapshot(page, "TitleMenu_new")["x"] >= 0, "Title was not prepared behind the loading card"
        assert snapshot(page)["audio_context"] == "suspended", "Audio was active before the gesture"
        assert page.locator("#loading").is_visible(), "Title was exposed before the gesture"
        page.screenshot(path=output / f"{name}-ready-before-opening.png")
        page.locator("#open-door").click(timeout=90_000, no_wait_after=True)
        page.locator("#loading").wait_for(state="detached", timeout=90_000)
        reveal_ms = page.evaluate("""performance.measure('test-reveal',
          'test-door-click', 'test-loading-removed').duration""")
        result["steps"]["reveal_ms"] = reveal_ms
        assert reveal_ms <= 200, f"Click to title reveal took {reveal_ms:.1f} ms"
        result["steps"]["native_audio_api"] = page.evaluate("typeof (window.AudioContext || window.webkitAudioContext)")
        assert result["steps"]["native_audio_api"] == "function", "This browser build has no native AudioContext"
        wait_until(page, "q.audio_context === 'running'", timeout=5000)
        result["steps"]["audio_context"] = "running"
        wait_until(page, "q.music === 'ready' && q.music_peak_db > -60 && q.music_track_id", timeout=20_000)
        timings = page.evaluate("""() => {
          const url = new URL(window.magicStorePackManifest.music.file, location.href).href;
          const transfer = performance.getEntriesByName(url).at(-1);
          const firstFrame = performance.getEntriesByName('test-first-game-frame').at(-1);
          const click = performance.getEntriesByName('test-door-click').at(-1);
          if (!transfer || !firstFrame || transfer.startTime < firstFrame.startTime) return null;
          return {
            audible_ms_after_download_and_click: performance.now() - Math.max(transfer.responseEnd, click.startTime),
            download_finished_before_click: transfer.responseEnd < click.startTime,
          };
        }""")
        assert timings is not None, "Music download must begin after the first game frame"
        result["steps"].update(timings)
        assert timings["audible_ms_after_download_and_click"] <= 3000, "Music became audible too late"
        result["steps"]["opening_music"] = snapshot(page)
        page.screenshot(path=output / f"{name}-title-after-opening.png")
        if not title_only:
            try:
                audio_gameplay(page, result)
            except Exception as error:
                result["gameplay_failure"] = str(error).splitlines()[0]
                page.screenshot(path=output / f"{name}-gameplay-failure.png")

        # A second origin context ensures the music file cannot arrive from HTTP cache.
        failure_context = browser.new_context(viewport={"width":1280,"height":720})
        failure_context.route(shell_music, lambda route: route.fulfill(status=404))
        failure = failure_context.new_page()
        blocked = True
        requests = []
        def music_response(route):
            requests.append(route.request.url)
            if blocked:
                route.fulfill(status=503, body="test offline")
            else:
                route.continue_()
        failure.route(re.compile(r"/music-[0-9a-f]+\.pck$"), music_response)
        # Hold the lighting paint callbacks until a real click can precede Godot's audio setup.
        failure.add_init_script("""(() => {
          const requestFrame = window.requestAnimationFrame.bind(window);
          const pressed = new Promise(resolve => {
            document.addEventListener('click', event => {
              if (event.target.id !== 'open-door') return;
              window.testAudioBeforeEarlyClick = window.magicStoreAudioState();
              setTimeout(resolve, 0);
            }, {capture:true});
          });
          window.requestAnimationFrame = callback => requestFrame(time => {
            const door = document.getElementById('open-door');
            if (door && !door.disabled && window.magicStoreAudioState?.() === 'unavailable') {
              pressed.then(() => requestFrame(callback));
            } else {
              callback(time);
            }
          });
        })()""")
        failure.goto(url, wait_until="commit", timeout=90_000)
        failure.wait_for_function("""() => {
          const door = document.getElementById('open-door');
          return door && !door.disabled && !door.hidden;
        }""", polling=100, timeout=120_000)
        bounds = failure.locator("#open-door").bounding_box()
        assert bounds, "Lighting button must have a visible bounding box"
        failure.mouse.click(bounds["x"] + bounds["width"] / 2, bounds["y"] + bounds["height"] / 2)
        state_before_click = failure.evaluate("window.testAudioBeforeEarlyClick")
        assert state_before_click == "unavailable", f"Audio state before early click: {state_before_click}"
        result["steps"]["early_click_before_audio"] = state_before_click
        failure.locator("#loading").wait_for(state="detached", timeout=120_000)
        wait_until(failure, "q.audio_context === 'running'", timeout=5000)
        result["steps"]["early_click_audio_context"] = "running"
        wait_until(failure, "q.music === 'failed'")
        assert len(requests) == 3, f"{len(requests)} music attempts"
        click(failure, "TitleMenu_settings")
        assert snapshot(failure, "WebMusicLoadStatus")["x"] >= 0, "music failure message missing"
        blocked = False
        click(failure, "WebMusicRetry")
        wait_until(failure, "q.music === 'ready' && q.music_peak_db > -60")
        result["steps"]["music_failure_then_manual_retry"] = len(requests)
        failure_context.close()
        if not title_only:
            settings_context = browser.new_context(viewport={"width":1280,"height":720})
            settings_context.route(shell_music, lambda route: route.fulfill(status=404))
            settings = settings_context.new_page()
            open_door(settings,url)
            try:
                settings_roundtrip(settings, url, database, output, name, result)
            except Exception as error:
                result["settings_failure"] = f"{type(error).__name__}: {error}".splitlines()[0]
                if settings_context.pages:
                    with suppress(PlaywrightError):
                        settings_context.pages[-1].screenshot(path=output / f"{name}-settings-failure.png")
            settings_context.close()
        assert not errors, dict(errors)
        result["passed"] = "gameplay_failure" not in result and "settings_failure" not in result
    except Exception as error:
        result["passed"] = False
        result["failure"] = str(error).splitlines()[0]
        result["errors"] = dict(errors)
        with suppress(PlaywrightError):
            result["last_sample"] = snapshot(page)
        with suppress(PlaywrightError):
            page.screenshot(path=output / f"{name}-failure.png", timeout=5000)
    finally:
        browser.close()
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("site", type=Path)
    parser.add_argument("report", type=Path)
    parser.add_argument("--browser", action="append", choices=("chromium", "webkit", "firefox"))
    parser.add_argument("--title-only", action="store_true")
    args = parser.parse_args()
    args.report.mkdir(parents=True, exist_ok=False)
    site = args.site.resolve()
    build = json.loads((site / "build-info.json").read_text(encoding="utf-8"))
    database, = build["persistent_paths"]
    server = ThreadingHTTPServer(("127.0.0.1", 0), partial(AudioHandler, directory=site))
    Thread(target=server.serve_forever,daemon=True).start()
    reports = {}
    try:
        with sync_playwright() as browsers:
            for name in args.browser or ("chromium", "webkit", "firefox"):
                options = {"channel":"chrome","args":["--enable-unsafe-swiftshader"]} if name == "chromium" else {}
                reports[name] = run_engine(getattr(browsers, name), options, f"http://127.0.0.1:{server.server_port}/",
                                           database, args.report, name, args.title_only)
                print(name, json.dumps(reports[name], ensure_ascii=False),flush=True)
                (args.report/"audio.json").write_text(json.dumps(reports,ensure_ascii=False,indent=2),encoding="utf-8")
    finally:
        server.shutdown()
        server.server_close()
    return 0 if all(item["passed"] for item in reports.values()) else 1


if __name__ == "__main__":
    raise SystemExit(main())
