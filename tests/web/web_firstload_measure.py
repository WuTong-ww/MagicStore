"""Timed first-open and warm revisit over the actual ModelScope static handler."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from threading import Thread
from urllib.parse import urlsplit

from playwright.sync_api import sync_playwright


INIT_SCRIPT = """
(() => {
  const trace = window.firstloadTrace = {marks:{}, progress:[]};
  const now = () => performance.now();
  const mark = (name) => { trace.marks[name] ??= now(); };
  trace.mark = mark;
  for (const key of ['instantiateStreaming', 'compileStreaming', 'instantiate']) {
    const original = WebAssembly[key];
    if (!original) continue;
    WebAssembly[key] = function (...args) {
      mark(key + 'Start');
      return original.apply(this, args).then(value => {
        mark(key + 'End');
        return value;
      });
    };
  }
  let boot;
  Object.defineProperty(window, 'MagicStoreBoot', {
    get: () => boot,
    set: value => {
      boot = value;
      const progress = boot.initializationProgress;
      boot.initializationProgress = fraction => {
        if (!trace.progress.some(row => row.fraction === fraction)) {
          trace.progress.push({fraction, at:now()});
        }
        progress(fraction);
      };
      const firstFrame = boot.firstFrame;
      boot.firstFrame = () => { mark('firstFrame'); return firstFrame(); };
    }
  });
  new MutationObserver(() => {
    const door = document.getElementById('open-door');
    if (!door) return;
    if (!door.hidden && !door.disabled) mark('doorReady');
    if (!door.disabled && door.textContent.trim() === door.dataset.ready &&
        document.getElementById('status')?.hidden) mark('titleReady');
  }).observe(document, {subtree:true, childList:true, attributes:true, characterData:true});
})();
"""


def prepare(source, dest, code):
    if dest.exists():
        raise ValueError(f"preserve earlier measurement directory: {dest}")
    shutil.copytree(source, dest)
    script = dest / "index.js"
    js = script.read_text(encoding="utf-8")
    patches = {
        "init: function (basePath) {": "init: function (basePath) { window.firstloadTrace?.mark('engineInit');",
        "me.rtenv = module;": "me.rtenv = module; window.firstloadTrace?.mark('engineReady');",
        "me.rtenv['callMain'](me.config.args);": "window.firstloadTrace?.mark('callMainStart'); me.rtenv['callMain'](me.config.args); window.firstloadTrace?.mark('callMainEnd');",
        "start: function (override) {": "start: function (override) { window.firstloadTrace?.mark('engineStart');",
    }
    for old, new in patches.items():
        if js.count(old) != 1:
            raise ValueError("engine instrumentation no longer matches: " + old)
        js = js.replace(old, new)
    script.write_text(js, encoding="utf-8", newline="\n")
    compressible = [path.name for path in dest.iterdir() if path.suffix in {".wasm",".pck",".js"}]
    subprocess.run(["node", str(code / "tools/modelscope_precompress.cjs")],
                   input=json.dumps(compressible), text=True, cwd=dest, check=True)


def observe(url, context, mbps):
    page = context.new_page()
    chrome = context.new_cdp_session(page)
    chrome.send("Network.enable")
    if mbps:
        chrome.send("Network.emulateNetworkConditions", {
            "offline": False, "latency": 0,
            "downloadThroughput": mbps * 1_000_000 / 8,
            "uploadThroughput": mbps * 1_000_000 / 8,
        })
    records = {}
    cached = set()
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    chrome.on("Network.requestServedFromCache", lambda event: cached.add(event["requestId"]))

    def response(event):
        row = event["response"]
        path = urlsplit(row["url"]).path
        if not path.endswith((".wasm", ".pck", ".js")) and path not in ("/","/index.html"):
            return
        headers = {name.lower(): value for name, value in row["headers"].items()}
        records[event["requestId"]] = {
            "path":path,"status":row["status"],"fromDiskCache":row.get("fromDiskCache",False),
            "fromServiceWorker":row.get("fromServiceWorker",False),
            "headers":{key:headers.get(key) for key in ["cache-control","etag","content-encoding","content-length","content-type","vary"]},
        }

    def done(event):
        if event["requestId"] in records:
            records[event["requestId"]]["encodedDataLength"] = event["encodedDataLength"]

    chrome.on("Network.responseReceived", response)
    chrome.on("Network.loadingFinished", done)
    page.add_init_script(INIT_SCRIPT)
    page.goto(url, wait_until="commit", timeout=180_000)
    page.wait_for_function("Boolean(window.firstloadTrace.marks.titleReady)", timeout=180_000, polling=100)
    data = page.evaluate("""
      () => ({
        marks:firstloadTrace.marks, progress:firstloadTrace.progress,
        milestones:performance.getEntriesByType('mark').filter(m => m.name.startsWith('magicstore:'))
          .map(m => ({name:m.name, at:m.startTime})),
        entries:[...performance.getEntriesByType('navigation'), ...performance.getEntriesByType('resource')]
          .map(r => ({path:new URL(r.name).pathname, start:r.startTime, responseStart:r.responseStart,
                      end:r.responseEnd, transfer:r.transferSize, encoded:r.encodedBodySize, decoded:r.decodedBodySize})),
      })
    """)
    for request_id, row in records.items():
        row["servedFromCache"] = request_id in cached
    data["responses"] = list(records.values())
    data["errors"] = errors
    page.close()
    assert not errors, errors
    return data


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("report", type=Path)
    parser.add_argument("--server-code", type=Path, required=True)
    parser.add_argument("--rates", type=int, nargs="+", default=[10,5])
    parser.add_argument("--runs", type=int, default=2)
    parser.add_argument("--expect-cached", action="store_true")
    args = parser.parse_args()
    args.server_code = args.server_code.resolve()
    sys.path.insert(0, str(args.server_code))
    for name in ("DEEPSEEK_API_KEY","DEEPSEEK_BASE_URL","DEEPSEEK_MODEL"):
        os.environ.pop(name, None)
    from server.web_app import create_server
    args.report.mkdir(parents=True, exist_ok=False)
    site = (args.report / "site").resolve()
    prepare(args.source,site,args.server_code)
    server = create_server(("127.0.0.1",0),site,db_path=args.report/"local.sqlite")
    worker = Thread(target=server.serve_forever,daemon=True)
    worker.start()
    url = f"http://127.0.0.1:{server.server_port}/"
    rows = []
    print("Browser measurement ready", args.report, flush=True)
    try:
        with sync_playwright() as p:
            options = {"channel":"chrome","args":["--enable-unsafe-swiftshader"],
                       "viewport":{"width":1280,"height":720}}
            for rate in args.rates:
                for run in range(1,args.runs+1):
                    profile = args.report / f"chrome-{rate}-{run}"
                    context = p.chromium.launch_persistent_context(profile, **options)
                    try:
                        for visit in ("cold","warm"):
                            row = dict(rate=rate,run=run,visit=visit,
                                       **observe(url,context,rate))
                            rows.append(row)
                            (args.report/"timing.json").write_text(json.dumps(rows,indent=2),encoding="utf-8")
                            print({key:row[key] for key in ("rate","run","visit","marks")}, flush=True)
                            if visit == "warm" and args.expect_cached:
                                assets = [entry for entry in row["entries"] if entry["path"].endswith(".wasm")
                                          or entry["path"].startswith("/core-")]
                                assert {entry["path"].rsplit(".",1)[-1] for entry in assets} == {"wasm","pck"}
                                assert all(entry["transfer"] == 0 for entry in assets), assets
                    finally:
                        context.close()

    finally:
        server.shutdown()
        server.server_close()
        worker.join()


if __name__ == "__main__":
    main()
