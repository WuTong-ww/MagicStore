"""Verify both case paths wait at the card step and resume when oracle is ready."""
import argparse
import base64
import hashlib
import json
import re
import time
from contextlib import suppress
from functools import partial
from http.server import ThreadingHTTPServer
from pathlib import Path
from threading import Thread

from playwright.sync_api import Error as PlaywrightError, sync_playwright

from web_audio_acceptance import QuietHandler, errors_for, open_door, snapshot, wait_until


def click(page, name, *, x_offset=0, y_offset=0):
    # Embedded-window positions can move during their opening animation.
    page.evaluate("() => {window.lastQaClickPoint = null}")
    page.wait_for_function("""name => {
      const q = window.magicStoreWebQA;
      if (!q) return false;
      q.sample(name);
      if (q.x < 0 || q.y < 0) {
        window.lastQaClickPoint = null;
        return false;
      }
      const key = Math.round(q.x) + ':' + Math.round(q.y);
      const last = window.lastQaClickPoint;
      const current = last && last.key === key ? {key,repeats:last.repeats+1} : {key,repeats:1};
      window.lastQaClickPoint = current;
      return current.repeats >= 4;
    }""", arg=name, polling=100, timeout=45_000)
    target = snapshot(page, name)
    page.mouse.click(target["x"] + x_offset, target["y"] + y_offset)


def seed_save(page, url, database, path):
    raw = path.read_bytes()
    envelope = json.loads(raw)
    payload = envelope["payload"]
    assert hashlib.sha256(payload.encode("utf-8")).hexdigest() == envelope["sha256"]
    save = json.loads(payload)
    case = save["divination"]["cases"][save["active_visit_id"]]
    assert case["case_id"] == "fixed_bread" and path.name == save["save_id"] + ".json"
    # Emscripten IDBFS v21 stores directories and regular files in FILE_DATA.
    page.goto(url + "build-info.json", wait_until="domcontentloaded")
    page.evaluate("""async ({database,name,contents}) => {
      const db = await new Promise((resolve,reject) => {
        const request = indexedDB.open(database,21);
        request.onupgradeneeded = () => request.result.createObjectStore('FILE_DATA').createIndex('timestamp','timestamp');
        request.onsuccess = () => resolve(request.result);
        request.onerror = () => reject(request.error);
      });
      const tx = db.transaction('FILE_DATA','readwrite');
      const store = tx.objectStore('FILE_DATA');
      const timestamp = new Date();
      const directory = database+'/saves';
      store.put({timestamp,mode:0o40777},directory);
      store.put({timestamp,mode:0o100666,contents:Uint8Array.from(atob(contents),c=>c.charCodeAt(0))},directory+'/'+name);
      await new Promise((resolve,reject) => {tx.oncomplete=resolve; tx.onerror=()=>reject(tx.error);});
      db.close();
    }""", {"database": database, "name": path.name, "contents": base64.b64encode(raw).decode()})
    return {"fixture_case": case["case_id"], "fixture_sha256": hashlib.sha256(raw).hexdigest()}


def finish_questions(page):
    if snapshot(page, "DismissCaseGuide")["x"] >= 0:
        click(page, "DismissCaseGuide")
    click(page, "CaseFlowPrimary")
    for number in (1, 2, 3):
        click(page, "CaseQuestion_0")
        wait_until(page, f"q.question_round >= {number}")



def enter_cards(page, held, report, prefix):
    assert not held and snapshot(page)["oracle"] == "queued", "Oracle requested before the card step"
    click(page, "CaseFlowPrimary")
    wait_until(page, "q.pending_pack === 'oracle' && q.oracle === 'loading' && q.revealed_count === 0")
    deadline = time.monotonic() + 5
    while not held and time.monotonic() < deadline:
        page.wait_for_timeout(50)
    assert len(held) == 1, f"Expected one held oracle request, got {len(held)}"
    assert snapshot(page, "CaseCard_0")["x"] < 0, "Card controls appeared before oracle was ready"
    waiting = snapshot(page)
    page.screenshot(path=report / f"{prefix}-waiting.png")
    held.pop().continue_()
    wait_until(page, "q.oracle === 'ready' && q.revealed_count === 0 && !q.pending_pack")
    return waiting


def check_first_card(browser, url, report):
    context = browser.new_context(viewport={"width": 1920, "height": 1080})
    page = context.new_page()
    held_world, held_oracle = [], []
    page.route(re.compile(r"/world-[0-9a-f]+[.]pck$"), lambda route: held_world.append(route))
    page.route(re.compile(r"/oracle-[0-9a-f]+[.]pck$"), lambda route: held_oracle.append(route))
    errors = errors_for(page)
    try:
        open_door(page, url)
        click(page, "TitleMenu_new")
        click(page, "TitleCreate")
        click(page, "CloseStoryNotes")
        click(page, "ReadMorningLetters")
        if snapshot(page, "FrontPrimaryPaper")["x"] < 0:
            click(page, "DrawerBookmark")
        click(page, "FrontPrimaryPaper")
        wait_until(page, "q.screen === 'consultation' && q.world === 'loading' && q.oracle === 'queued'")
        finish_questions(page)
        waiting = enter_cards(page, held_oracle, report, "first-oracle")
        click(page, "CaseCard_2", y_offset=-70)
        wait_until(page, "q.revealed_count === 1 && q.world === 'loading' && !q.pending_pack")
        assert len(held_world) == 1 and not errors, (len(held_world), dict(errors))
        page.screenshot(path=report / "first-oracle-resumed.png")
        return {"waiting": waiting, "resumed": snapshot(page)}
    except (AssertionError, PlaywrightError, RuntimeError):
        with suppress(PlaywrightError):
            page.screenshot(path=report / "first-oracle-failure.png", timeout=5000)
        raise
    finally:
        for route in held_world + held_oracle:
            with suppress(PlaywrightError):
                route.abort()
        context.close()


def check_card(page, held, result, report):
    click(page, "TitleMenu_continue")
    click(page, "LoadSelectedSave")
    wait_until(page, "q.screen === 'consultation' && q.world === 'ready'", timeout=30_000)
    finish_questions(page)
    result["waiting"] = enter_cards(page, held, report, "oracle")
    click(page, "CaseCard_0", y_offset=-70)
    wait_until(page, "q.revealed_count === 1 && !q.pending_pack")
    result["resumed"] = snapshot(page)
    page.screenshot(path=report / "oracle-resumed.png")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("site", type=Path)
    parser.add_argument("report", type=Path)
    parser.add_argument("save", type=Path, help="A hotfix2_clicks.gd save with fixed_bread active")
    parser.add_argument("--browser", choices=("chromium", "webkit"), default="chromium")
    args = parser.parse_args()
    args.report.mkdir(parents=True, exist_ok=False)
    site = args.site.resolve()
    build = json.loads((site / "build-info.json").read_text(encoding="utf-8"))
    assert build["variant"] == "preview" and "oracle" in build["packs"]
    database, = build["persistent_paths"]
    server = ThreadingHTTPServer(("127.0.0.1", 0), partial(QuietHandler, directory=site))
    Thread(target=server.serve_forever, daemon=True).start()
    url = f"http://127.0.0.1:{server.server_port}/"
    result = {}
    try:
        with sync_playwright() as browsers:
            options = {"channel": "chrome", "args": ["--enable-unsafe-swiftshader"]} if args.browser == "chromium" else {}
            browser = getattr(browsers, args.browser).launch(**options)
            result.update(browser=args.browser, browser_version=browser.version)
            page = browser.new_page(viewport={"width": 1920, "height": 1080})
            held = []
            page.route(re.compile(r"/oracle-[0-9a-f]+\.pck$"), lambda route: held.append(route))
            errors = errors_for(page)
            try:
                result["first_case_while_world_downloads"] = check_first_card(browser, url, args.report)
                result.update(seed_save(page, url, database, args.save))
                open_door(page, url)
                check_card(page, held, result, args.report)
                assert not errors, dict(errors)
            except (AssertionError, PlaywrightError, RuntimeError):
                result["held_requests"] = len(held)
                with suppress(PlaywrightError):
                    result["last_observed"] = snapshot(page)
                with suppress(PlaywrightError):
                    page.screenshot(path=args.report / "failure.png", timeout=5000)
                raise
            finally:
                result["errors"] = dict(errors)
                for route in held:
                    with suppress(PlaywrightError):
                        route.abort()
                browser.close()
    finally:
        server.shutdown()
        server.server_close()
        (args.report / "state.json").write_text(json.dumps(result, indent=2), encoding="utf-8")
    print(json.dumps(result), flush=True)


if __name__ == "__main__":
    main()
