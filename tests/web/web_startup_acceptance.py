"""Check queued navigation at 5 Mbps and legacy cache removal with an existing save."""
import argparse
from functools import partial
import gzip
from http.server import ThreadingHTTPServer
import json
from pathlib import Path
from threading import Thread
from urllib.parse import urlsplit

from playwright.sync_api import sync_playwright

from web_audio_acceptance import QuietHandler, click, errors_for, open_door, snapshot, wait_until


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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("site", type=Path)
    parser.add_argument("report", type=Path)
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
            context = browser.new_context(viewport={"width":1280,"height":720})
            page = context.new_page()
            errors = errors_for(page)
            held_world = []
            world_pattern = "**/world-*.pck"
            page.route(world_pattern, lambda route: held_world.append(route))
            url = f"http://127.0.0.1:{server.server_port}/"
            page.goto(url, wait_until="commit")
            door = page.locator("#open-door")
            page.wait_for_function("!document.getElementById('open-door').disabled")
            chrome = context.new_cdp_session(page)
            chrome.send("Network.enable")
            chrome.send("Network.setCacheDisabled", {"cacheDisabled":True})
            chrome.send("Network.emulateNetworkConditions", {
                "offline":False,"latency":0,"downloadThroughput":625000,"uploadThroughput":625000})
            door.click(no_wait_after=True)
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
            wait_until(page,"q.screen === 'workshop' && q.world === 'ready' && !q.pending_pack",timeout=45_000)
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
            page.locator("#open-door").click(timeout=90_000, no_wait_after=True)
            page.wait_for_function("""() => {
              const q = window.magicStoreWebQA;
              if (!q) return false;
              q.sample('TitleMenu_continue');
              return q.x >= 0;
            }""",timeout=90_000)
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
