"""Measure a public Godot export on an isolated local origin with Chrome."""
import argparse
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from functools import partial
import gzip
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
from threading import Thread

import brotli
from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright

from pck_audit import directory


PAINT_PROBE = """
() => {
  const timing = window.webSizeTiming = {};
  new PerformanceObserver(list => {
    for (const entry of list.getEntries()) {
      if (entry.identifier === 'websize-cover' && timing.cover === undefined) {
        timing.cover = entry.renderTime || entry.startTime;
      }
    }
  }).observe({type: 'element', buffered: true});
  const observation = new MutationObserver(() => {
    document.querySelector('#loading-cover')?.setAttribute('elementtiming', 'websize-cover');
  });
  observation.observe(document, {childList: true, subtree: true});
  function frame() {
    const overlay = document.querySelector('#loading');
    if (overlay && !overlay.hidden) timing.sawOverlay = true;
    if (timing.sawOverlay && (!overlay || overlay.hidden) && timing.title === undefined) {
      observation.disconnect();
      requestAnimationFrame(() => { timing.title = performance.now(); });
      return;
    }
    requestAnimationFrame(frame);
  }
  requestAnimationFrame(frame);
}
"""

STORAGE_PROBE = """
async () => {
  const cachesByName = {};
  for (const name of await caches.keys()) {
    const cache = await caches.open(name);
    cachesByName[name] = {};
    for (const request of await cache.keys()) {
      const response = await cache.match(request);
      cachesByName[name][request.url] = (await response.arrayBuffer()).byteLength;
    }
  }
  const indexedDBStores = {};
  for (const entry of await indexedDB.databases()) {
    const database = await new Promise((resolve, reject) => {
      const request = indexedDB.open(entry.name);
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
    const counts = indexedDBStores[entry.name] = {};
    for (const name of Array.from(database.objectStoreNames)) {
      counts[name] = await new Promise((resolve, reject) => {
        const request = database.transaction(name).objectStore(name).getAll();
        request.onsuccess = () => resolve({
          entries: request.result.length,
          file_bytes: request.result.reduce((bytes, row) => bytes + (row?.contents?.byteLength || 0), 0),
        });
        request.onerror = () => reject(request.error);
      });
    }
    database.close();
  }
  return {estimate: await navigator.storage.estimate(),
          cache_storage: cachesByName, indexed_db: indexedDBStores,
          service_workers: (await navigator.serviceWorker.getRegistrations()).map(reg => reg.scope),
          controller: navigator.serviceWorker.controller?.scriptURL ?? null};
}
"""


def compressed_file(root, path):
    data = path.read_bytes()
    gzipped = gzip.compress(data, compresslevel=6, mtime=0)
    brotli_size = len(brotli.compress(data, quality=5))
    return path.relative_to(root).as_posix(), gzipped, {
        "bytes": len(data), "gzip": len(gzipped), "brotli": brotli_size
    }


def source_directory(row):
    path = Path(row["source"])
    depth = 3 if path.parts[:2] == ("assets", "generated_scenes") else 2
    return "/".join(path.parts[:depth]) if len(path.parts) > depth else path.parent.as_posix()


def pack_report(path):
    pack = directory(path)
    totals = defaultdict(int)
    for row in pack["files"]:
        totals[source_directory(row)] += row["bytes"]
    pack["directory_bytes"] = dict(sorted(totals.items(), key=lambda row: -row[1]))
    pack["largest"] = sorted(pack["files"], key=lambda row: -row["bytes"])[:30]
    return pack


class MeasurementServer(SimpleHTTPRequestHandler):
    def __init__(self, *args, directory, responses, **kwargs):
        self.responses = responses
        super().__init__(*args, directory=str(directory), **kwargs)

    def log_message(self, format, *args):
        pass

    def do_GET(self):
        path = Path(self.translate_path(self.path))
        if path.is_dir():
            path /= "index.html"
        if path not in self.responses:
            self.send_error(404)
            return
        response = self.responses[path]
        self.send_response(200)
        self.send_header("Content-Type", self.guess_type(str(path)))
        self.send_header("Content-Encoding", "gzip")
        self.send_header("Content-Length", str(len(response)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(response)


def changed_fraction(before, after):
    # The center dialog changes the canvas substantially. Ignore ordinary hover effects
    # on the menu button by comparing the center well above its hit area.
    region = (400, 230, 880, 365)
    with Image.open(before) as left, Image.open(after) as right:
        diff = ImageChops.difference(left.convert("RGB").crop(region), right.convert("RGB").crop(region))
        return sum(max(pixel) > 32 for pixel in diff.getdata()) / (diff.width * diff.height)


def measure(browser, url, chrome_version, mbps, output, title_point, latency):
    context = browser.new_context(viewport={"width": 1280, "height": 720})
    context.add_init_script(f'({PAINT_PROBE})()')
    page = context.new_page()
    session = context.new_cdp_session(page)
    session.send("Network.enable")
    session.send("Network.setCacheDisabled", {"cacheDisabled": True})
    session.send("Network.emulateNetworkConditions", {
        "offline": False, "latency": latency, "downloadThroughput": mbps * 1_000_000 / 8,
        "uploadThroughput": mbps * 1_000_000 / 8,
    })
    transferred = {}
    errors = []
    session.on("Network.responseReceived", lambda event: transferred.update({
        event["requestId"]: {"url": event["response"]["url"], "status": event["response"]["status"]}
    }))
    session.on("Network.loadingFinished", lambda event: transferred.get(event["requestId"], {}).update({
        "encoded_bytes": int(event["encodedDataLength"])
    }))
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.goto(url, wait_until="commit", timeout=120000)
    page.wait_for_function("window.webSizeTiming?.cover !== undefined", timeout=120000)
    page.screenshot(path=output / "cover.png", timeout=120000)
    door = page.locator("#open-door")
    if door.count():
        door.wait_for(state="visible", timeout=120000)
        door.click(timeout=120000)
    page.wait_for_function("window.webSizeTiming?.title !== undefined", timeout=120000)
    page.screenshot(path=output / "title.png", timeout=120000)
    click_ms = page.evaluate("performance.now()")
    page.mouse.click(*title_point)
    page.wait_for_timeout(300)
    page.screenshot(path=output / "title-click.png", timeout=120000)
    changed = changed_fraction(output / "title.png", output / "title-click.png")
    storage = page.evaluate(STORAGE_PROBE)
    timing = page.evaluate("window.webSizeTiming")
    context.close()
    return {
        "chrome": chrome_version, "download_mbps": mbps, "latency_ms": latency,
        "cover_ms": timing["cover"], "title_frame_ms": timing["title"],
        "click_ms": click_ms, "click_position": title_point, "click_changed_center_fraction": changed,
        "click_confirmed": changed > 0.05, "transferred_bytes": sum(row.get("encoded_bytes", 0) for row in transferred.values()),
        "responses": list(transferred.values()), "storage": storage, "page_errors": errors,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("site", type=Path)
    parser.add_argument("report_dir", type=Path)
    parser.add_argument("--chrome", default=r"C:\Program Files\Google\Chrome\Application\chrome.exe")
    parser.add_argument("--mbps", type=int, default=50)
    parser.add_argument("--latency", type=int, default=0)
    parser.add_argument("--runs", type=int, default=3)
    parser.add_argument("--title-click", type=int, nargs=2, default=(767, 413))
    args = parser.parse_args()
    site = args.site.resolve()
    args.report_dir.mkdir(parents=True, exist_ok=False)
    files = sorted(path for path in site.rglob("*") if path.is_file())
    report = {"compression": {"gzip_level": 6, "brotli_quality": 5}, "files": {}, "packs": {}}
    responses = {}
    with ThreadPoolExecutor(max_workers=2) as workers:
        measurements = workers.map(partial(compressed_file, site), files)
        for name, payload, sizes in measurements:
            report["files"][name] = sizes
            responses[site / name] = payload
            if name.endswith(".pck"):
                report["packs"][name] = pack_report(site / name)
    (args.report_dir / "sizes.json").write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding="utf-8")
    server = ThreadingHTTPServer(("127.0.0.1", 0), partial(MeasurementServer, directory=site, responses=responses))
    Thread(target=server.serve_forever, daemon=True).start()
    passed = True
    try:
        with sync_playwright() as playwright:
            browser = playwright.chromium.launch(executable_path=args.chrome, args=["--enable-unsafe-swiftshader"])
            for index in range(args.runs):
                output = args.report_dir / f"chrome-{index + 1}"
                output.mkdir()
                result = measure(browser, f"http://127.0.0.1:{server.server_port}/", browser.version,
                                 args.mbps, output, tuple(args.title_click), args.latency)
                passed &= result["click_confirmed"] and not result["page_errors"]
                (output / "timings.json").write_text(json.dumps(result, indent=2), encoding="utf-8")
                print(json.dumps({key: result[key] for key in ("cover_ms", "title_frame_ms", "click_ms",
                                 "click_confirmed", "transferred_bytes")}), flush=True)
            browser.close()
    finally:
        server.shutdown()
        server.server_close()
    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
