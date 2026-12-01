"""Check queued navigation at 5 Mbps and legacy cache removal with an existing save."""
import argparse
from base64 import b64decode
from functools import partial
import gzip
from http.server import ThreadingHTTPServer
import json
from pathlib import Path
from threading import Thread
from time import time
from urllib.parse import urlsplit

from playwright.sync_api import sync_playwright

from web_audio_acceptance import QuietHandler, click, enter_game, errors_for, snapshot, wait_until


class WorkerFixture(QuietHandler):
    def __init__(self, *args, pack_responses, **kwargs):
        self.pack_responses = pack_responses
        super().__init__(*args, **kwargs)

    def do_GET(self):
        if self.path == "/index.service.worker.js":
            body = b"self.addEventListener('activate', event => event.waitUntil(self.clients.claim()));"
            self.send_response(200)
            self.send_header("Content-Type", "application/javascript")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        pack = self.pack_responses.get(urlsplit(self.path).path)
        if pack is not None and "gzip" in self.headers.get("Accept-Encoding", ""):
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Encoding", "gzip")
            self.send_header("Content-Length", str(len(pack)))
            self.end_headers()
            try:
                self.wfile.write(pack)
            except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError):
                pass
            return
        super().do_GET()


def observe_opening(page):
    page.evaluate("""() => {
      const overlay = document.getElementById('loading');
      const status = document.getElementById('status');
      const door = document.getElementById('open-door');
      const progress = document.getElementById('progress');
      const boot = window.MagicStoreBoot;
      const firstFrame = boot.firstFrame;
      const observation = window.testOpening = {
        frames: 0, coveredFrames: 0, lightingFrames: 0, signaled: false, releasedAt: null,
        removedAt: null, obscured: false
      };
      let clicked = false;
      door.addEventListener('click', () => { clicked = true; }, { once: true });
      boot.firstFrame = () => { observation.signaled = true; };
      observation.release = () => {
        observation.releasedAt = observation.frames;
        firstFrame();
      };
      const observer = new MutationObserver(() => {
        if (!clicked || overlay.isConnected) return;
        observation.removedAt = observation.frames;
        observer.disconnect();
      });
      observer.observe(overlay.parentNode, { childList: true });
      function sample() {
        if (!overlay.isConnected) return;
        observation.frames++;
        if (!clicked && !door.disabled && door.textContent === door.dataset.lighting && !progress.hidden) {
          observation.lightingFrames++;
        }
        if (clicked && observation.releasedAt === null) {
          const rect = status.getBoundingClientRect();
          const top = document.elementFromPoint(rect.x + rect.width / 2, rect.y + rect.height / 2);
          if (overlay.contains(top) && rect.height > 0 && !progress.hidden &&
              status.textContent === door.dataset.opening) {
            observation.coveredFrames++;
          } else {
            observation.obscured = true;
          }
        }
        requestAnimationFrame(sample);
      }
      requestAnimationFrame(sample);
    }""")


def capture_opening_times(page, chrome, door, report):
    targets = (1, 5, 15)
    samples = {}
    clicked_at = None

    def on_frame(frame):
        chrome.send("Page.screencastFrameAck", {"sessionId": frame["sessionId"]})
        if clicked_at is None:
            return
        timestamp = frame["metadata"].get("timestamp", 0) - clicked_at
        for second in targets:
            if 0 <= timestamp <= second and (second not in samples or timestamp > samples[second][0]):
                samples[second] = (timestamp, frame["data"])

    bounds = door.bounding_box()
    assert bounds, "Opening button must have a visible bounding box"
    chrome.on("Page.screencastFrame", on_frame)
    chrome.send("Page.startScreencast", {"format": "png"})
    try:
        clicked_at = time()
        page.mouse.click(bounds["x"] + bounds["width"] / 2, bounds["y"] + bounds["height"] / 2)
        page.wait_for_timeout(1000 * targets[-1])
    finally:
        chrome.send("Page.stopScreencast")
        chrome.remove_listener("Page.screencastFrame", on_frame)
    assert set(samples) == set(targets), "Browser compositor did not capture every opening checkpoint"
    # An old composited frame stays on screen until it is replaced, including during a long task.
    for second, (_, frame) in samples.items():
        (report / f"opening-{second:02d}s.png").write_bytes(b64decode(frame))
    return {str(second): {"displayed_frame_s": round(timestamp, 3)}
            for second, (timestamp, _) in samples.items()}


def finish_opening(page, report, hold_seconds):
    page.wait_for_function("window.testOpening.signaled", timeout=120_000)
    page.locator("#paper").wait_for(state="visible")
    if hold_seconds:
        page.wait_for_timeout(1000 * hold_seconds)
    page.screenshot(path=report / "last-loading-card.png")
    page.evaluate("window.testOpening.release()")
    page.locator("#loading").wait_for(state="detached")
    result = page.evaluate("window.testOpening")
    assert result["lightingFrames"] > 0, "Lighting progress was never visible before clicking"
    assert result["coveredFrames"] > 0 and not result["obscured"], "Loading card was obscured before title presentation"
    assert result["removedAt"] > result["releasedAt"], "Loading card was removed before the browser could paint the title"
    page.screenshot(path=report / "title-after-opening.png")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("site", type=Path)
    parser.add_argument("report", type=Path)
    parser.add_argument("--viewport", choices=("1280x720", "1920x1080"), default="1280x720")
    parser.add_argument("--hold-title-signal", type=int, default=0, metavar="SECONDS")
    parser.add_argument("--timed-opening-screenshots", action="store_true",
                        help="Throttle from navigation and capture the opening at 1, 5 and 15 seconds")
    args = parser.parse_args()
    args.report.mkdir(parents=True, exist_ok=False)
    site = args.site.resolve()
    packed = {"/" + file.name: gzip.compress(file.read_bytes(), compresslevel=6, mtime=0)
              for file in site.glob("*.pck")}
    server = ThreadingHTTPServer(("127.0.0.1",0), partial(WorkerFixture,directory=site,pack_responses=packed))
    Thread(target=server.serve_forever,daemon=True).start()
    result = {}
    try:
        with sync_playwright() as playwright:
            browser = playwright.chromium.launch(channel="chrome",args=["--enable-unsafe-swiftshader"])
            width, height = map(int, args.viewport.split("x"))
            context = browser.new_context(viewport={"width":width,"height":height})
            page = context.new_page()
            errors = errors_for(page)
            held_world = []
            world_pattern = "**/world-*.pck"
            page.route(world_pattern, lambda route: held_world.append(route))
            url = f"http://127.0.0.1:{server.server_port}/"
            def throttle():
                chrome.send("Network.emulateNetworkConditions", {
                    "offline": False, "latency": 0,
                    "downloadThroughput": 625000, "uploadThroughput": 625000
                })

            chrome = context.new_cdp_session(page)
            chrome.send("Network.enable")
            chrome.send("Network.setCacheDisabled", {"cacheDisabled": True})
            if args.timed_opening_screenshots:
                throttle()
            page.goto(url, wait_until="commit")
            door = page.locator("#open-door")
            door.wait_for(state="visible", timeout=150_000)
            page.wait_for_function("Boolean(window.MagicStoreBoot)", timeout=150_000)
            observe_opening(page)
            page.wait_for_function("!document.getElementById('open-door').disabled", timeout=150_000)
            assert door.get_attribute("data-lighting"), "The door is missing its lighting state"
            if not args.timed_opening_screenshots:
                throttle()
            page.wait_for_function("window.testOpening.lightingFrames > 0", timeout=15_000)
            page.wait_for_function("document.getElementById('progress').max === 1 && "
                                   "document.getElementById('progress').value > 0", timeout=120_000)
            page.screenshot(path=args.report / "lighting-before-opening.png")
            if args.timed_opening_screenshots:
                result["opening_screenshots"] = capture_opening_times(page, chrome, door, args.report)
            else:
                door.click(no_wait_after=True)
            result["opening_handoff"] = finish_opening(page, args.report, args.hold_title_signal)
            page.wait_for_function("Boolean(window.magicStoreWebQA)", timeout=90_000)
            click(page,"TitleMenu_new")
            click(page,"TitleCreate")
            click(page,"CloseStoryNotes",timeout=90_000)
            click(page,"Navigate_workshop")
            wait_until(page,"q.pending_pack === 'world'",timeout=5000)
            result["world_prompt_before_mount"] = snapshot(page)
            page.screenshot(path=args.report/"waiting-5mbps.png")
            click(page,"Navigate_front")
            wait_until(page,"q.screen === 'front' && !q.pending_pack && q.world !== 'ready'",timeout=5000)
            result["alternate_click_cancelled_wait"] = snapshot(page)
            click(page,"Navigate_workshop")
            wait_until(page,"q.pending_pack === 'world'",timeout=5000)
            assert len(held_world) == 1, "The queued navigation must share the startup world request"
            held_world.pop().continue_()
            page.unroute(world_pattern)
            # Allow the shaped world transfer to finish and the engine to mount it.
            wait_until(page,"q.screen === 'workshop' && q.world === 'ready' && !q.pending_pack",timeout=90_000)
            result["world_auto_resumed"] = snapshot(page)
            page.screenshot(path=args.report/"resumed-5mbps.png")
            chrome.detach()

            await_ready = """async () => {
              const cache = await caches.open('legacy-qa');
              await cache.put('/index.pck', new Response('old game pack'));
              await cache.put('/index.wasm', new Response('old game wasm'));
              await cache.put('/elsewhere/keep.txt', new Response('other application'));
              await navigator.serviceWorker.register('/index.service.worker.js');
              await navigator.serviceWorker.ready;
            }"""
            page.evaluate(await_ready)
            page.wait_for_function("navigator.serviceWorker.controller !== null")
            page.reload(wait_until="commit")
            page.wait_for_function("""async () => {
              const cache = await caches.open('legacy-qa');
              return !(await cache.match('/index.pck')) && !(await cache.match('/index.wasm')) &&
                !!(await cache.match('/elsewhere/keep.txt')) &&
                !(await navigator.serviceWorker.getRegistrations()).length;
            }""",timeout=45_000)
            enter_game(page)
            page.wait_for_function("""() => {
              const q = window.magicStoreWebQA;
              if (!q) return false;
              q.sample('TitleMenu_continue');
              return q.x >= 0;
            }""",timeout=90_000)
            page.locator("#loading").wait_for(state="detached", timeout=90_000)
            click(page, "TitleMenu_continue")
            click(page, "LoadSelectedSave")
            page.wait_for_function("""() => {
              const q = window.magicStoreWebQA;
              q.sample('TitleMenu_continue');
              if (q.x >= 0) return false;
              q.sample('DrawerBookmark');
              return q.screen === 'front' && q.x >= 0;
            }""", timeout=90_000)
            result["save_available_after_cache_cleanup"] = True
            result["unrelated_cache_entry_preserved"] = True
            result["errors"] = dict(errors)
            assert not errors, dict(errors)
            page.screenshot(path=args.report/"save-after-cache-cleanup.png")
            browser.close()
    finally:
        server.shutdown()
        server.server_close()
        (args.report/"state.json").write_text(json.dumps(result,indent=2),encoding="utf-8")
    print(json.dumps(result),flush=True)


if __name__ == "__main__":
    main()
