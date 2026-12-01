"""Verify coalesced progress, checkpoints, and old saves in Chrome."""
import argparse
import base64
from contextlib import suppress
from functools import partial
import hashlib
from http.server import ThreadingHTTPServer
import json
from pathlib import Path
from threading import Thread

from playwright.sync_api import Error as PlaywrightError, sync_playwright

from web_audio_acceptance import QuietHandler, errors_for, snapshot, wait_until
from web_oracle_acceptance import click as stable_click
from web_oracle_acceptance import finish_questions


class Handler(QuietHandler):
    def do_POST(self):
        if self.path == "/__r4perf":
            self.rfile.read(int(self.headers.get("Content-Length", 0)))
            self.send_response(204)
        else:
            self.send_error(404)
        self.end_headers()


def open_door(page, url):
    page.goto(url, wait_until="commit", timeout=120_000)
    page.locator("#open-door").click(no_wait_after=True, timeout=120_000)
    page.wait_for_function("Boolean(window.magicStoreWebQA) && !document.getElementById('loading')", timeout=150_000)


def click(page, name, *, y_offset=0):
    page.wait_for_function("""name => {
      const q=window.magicStoreWebQA; q.sample(name);
      return q.x>=0 && q.y>=0;
    }""",arg=name,timeout=90_000,polling=50)
    target = snapshot(page, name)
    page.mouse.click(target["x"],target["y"]+y_offset)


def game_stamp(page):
    return page.evaluate("""() => {
      const q = window.magicStoreWebQA;
      q.sample();
      return {id:q.save_id, version:q.save_version, at:performance.now()};
    }""")


def load_files(page, database, save_id):
    values = page.evaluate("""async ([database, id]) => {
      const db = await new Promise((resolve, reject) => {
        const request = indexedDB.open(database, 21);
        request.onsuccess = () => resolve(request.result);
        request.onerror = () => reject(request.error);
      });
      try {
        const store = db.transaction('FILE_DATA').objectStore('FILE_DATA');
        function load(suffix) {
          return new Promise((resolve, reject) => {
            const req = store.get(database + '/saves/' + id + '.json' + suffix);
            req.onsuccess = () => resolve(req.result ? new TextDecoder().decode(req.result.contents) : null);
            req.onerror = () => reject(req.error);
          });
        }
        return await Promise.all([load(''), load('.bak')]);
      } finally {
        db.close();
      }
    }""", [database, save_id])
    saves = []
    for raw in values:
        if raw is None:
            saves.append(None)
            continue
        envelope = json.loads(raw)
        assert envelope["format"] == "midnight-grocery-save-v1"
        assert hashlib.sha256(envelope["payload"].encode()).hexdigest() == envelope["sha256"]
        data = json.loads(envelope["payload"])
        assert data["save_id"] == save_id
        saves.append(data)
    return saves


def seed_old_save(page, database, fixture):
    raw = fixture.read_bytes()
    state = json.loads(json.loads(raw)["payload"])
    page.evaluate("""async ([database, id, raw]) => {
      const request = indexedDB.open(database, 21);
      request.onupgradeneeded = () => request.result.createObjectStore('FILE_DATA')
        .createIndex('timestamp', 'timestamp');
      const db = await new Promise((resolve, reject) => {
        request.onsuccess = () => resolve(request.result);
        request.onerror = () => reject(request.error);
      });
      const tx = db.transaction('FILE_DATA', 'readwrite');
      const store = tx.objectStore('FILE_DATA');
      const timestamp = new Date();
      store.put({timestamp, mode:0o40777}, database + '/saves');
      store.put({timestamp, mode:0o100666, contents:Uint8Array.from(atob(raw), c => c.charCodeAt(0))},
        database + '/saves/' + id + '.json');
      await new Promise((resolve, reject) => {tx.oncomplete=resolve; tx.onabort=()=>reject(tx.error);});
      db.close();
    }""", [database, state["save_id"], base64.b64encode(raw).decode()])
    return state


def start_case(page, url):
    open_door(page, url + "?r4perf=1")
    click(page, "TitleMenu_new")
    stable_click(page, "TitleCreate")
    click(page, "CloseStoryNotes")
    click(page, "ReadMorningLetters")
    if snapshot(page, "FrontPrimaryPaper")["x"] < 0:
        click(page, "DrawerBookmark")
    click(page, "FrontPrimaryPaper")
    wait_until(page, "q.screen === 'consultation'", timeout=35_000)
    finish_questions(page)
    stable_click(page, "CaseFlowPrimary")
    wait_until(page, "q.case_phase === 'cards' && q.oracle === 'ready' && q.revealed_count === 0")
    if snapshot(page, "DismissCaseGuide")["x"] >= 0:
        stable_click(page, "DismissCaseGuide")
    for index, count in ((2, 1), (4, 2), (3, 3)):
        click(page, f"CaseCard_{index}", y_offset=-70)
        wait_until(page, f"q.revealed_count >= {count}")
    click(page, "CaseFlowPrimary")
    wait_until(page, "q.case_phase === 'deduction'")


def fill_slot(page, materials, index):
    target = f"CaseSlot_{index}"
    if index == len(materials["slots"]) - 1:
        pane = snapshot(page, "CaseNotebookSlotsScroll")
        prior = snapshot(page, target)
        page.mouse.move(pane["x"], pane["y"])
        page.mouse.wheel(0, page.viewport_size["height"])
        page.wait_for_function("""([name, oldY]) => {
          const q=window.magicStoreWebQA; q.sample(name);
          return q.x >= 0 && q.y < oldY && q.y - 25 >= 0 && q.y - 25 < innerHeight;
        }""", arg=[target, prior["y"]], timeout=6000)
    slot = materials["slots"][index]
    evidence = next(i for i, slots in enumerate(materials["evidence"]) if slot in slots)
    stable_click(page, f"CaseEvidence_{evidence}")
    stable_click(page, target, y_offset=-25)


def burst_and_close(context, url, database, report):
    page = context.new_page()
    errors = errors_for(page)
    start_case(page, url)
    materials = page.evaluate("() => {const q=window.magicStoreWebQA; q.sample(); return JSON.parse(q.case_materials);}")
    fill_slot(page, materials, 0)
    prior = game_stamp(page)["version"]
    click(page, "CaseSlot_0/CaseAnswer_0")
    wait_until(page, f"q.save_version > {prior}")
    first = game_stamp(page)
    assert first["id"] and first["version"] > 1
    before = page.evaluate("() => window.r4perf.length")
    accepted = []
    for round_number in range(20):
        click(page, f"CaseSlot_0/CaseAnswer_{(round_number + 1) % 2}")
        expected = first["version"] + round_number + 1
        wait_until(page, f"q.save_version === {expected}")
        accepted.append(game_stamp(page))
    finish = page.evaluate("""i => ({at:performance.now(), rows:window.r4perf.slice(i).filter(r=>r.kind==='save'||r.label==='save_indexeddb')})""", before)
    assert not errors, errors
    page.close()

    reopened = context.new_page()
    reopened.goto(url + "build-info.json")
    restored, backup = load_files(reopened, database, first["id"])
    assert restored and backup is None, "ordinary actions must leave the backup untouched"
    assert first["version"] <= restored["state_version"] <= accepted[-1]["version"]
    assert any(row.get("action_type") == "new_game" for row in restored["processed_actions"].values())
    lost = [row for row in accepted if row["version"] > restored["state_version"]]
    oldest_lost_ms = finish["at"] - lost[0]["at"] if lost else 0

    writes = len([row for row in finish["rows"] if row["label"] == "web_progress"])
    assert writes <= 1 + int((finish["at"] - first["at"]) / 3000)
    assert all(row["label"] == "web_progress" for row in finish["rows"] if row["kind"] == "save"), finish["rows"]
    report["burst_save_timings"] = finish["rows"]
    report.update(clicks=20, duration_ms=finish["at"] - first["at"], writes=writes,
                  accepted_version=accepted[-1]["version"], restored_version=restored["state_version"],
                  lost=len(lost), oldest_lost_ms=oldest_lost_ms)
    print(f"20 actions over {report['duration_ms']:.0f} ms, {writes} background writes, "
          f"versions {accepted[-1]['version']} → {restored['state_version']}, loss window {oldest_lost_ms:.0f} ms", flush=True)
    report["within_three_seconds"] = oldest_lost_ms <= 3000

    open_door(reopened, url + "?r4perf=1")
    click(reopened, "TitleMenu_continue")
    stable_click(reopened, "LoadSelectedSave")
    wait_until(reopened, "q.screen === 'consultation' && q.case_phase === 'deduction'", timeout=35_000)
    wait_until(reopened, "(q.sample('TitleControl'), q.x < 0)", timeout=60_000)
    for index in range(1, len(materials["slots"])):
        fill_slot(reopened, materials, index)
        version = game_stamp(reopened)["version"]
        click(reopened, f"CaseSlot_{index}/CaseAnswer_0")
        wait_until(reopened, f"q.save_version > {version}")
    click(reopened, "CaseFlowPrimary")
    click(reopened, "CaseAdvicePaper_0")
    click(reopened, "CaseFlowPrimary")
    wait_until(reopened, "q.case_phase === 'closed'", timeout=35_000)
    closed = game_stamp(reopened)
    reopened.close()
    check = context.new_page()
    check.goto(url + "build-info.json")
    restored, backup = load_files(check, database, closed["id"])
    assert backup is not None and restored["state_version"] == closed["version"]
    assert any(row.get("action_type") == "case_close" for row in restored["processed_actions"].values())
    report["case_close_version"] = closed["version"]
    open_door(check, url)
    click(check, "TitleMenu_continue")
    stable_click(check, "LoadSelectedSave")
    wait_until(check, "q.screen === 'consultation' && q.case_phase === 'closed'", timeout=35_000)
    report["case_close_reopened"] = True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("site", type=Path)
    parser.add_argument("report", type=Path)
    args = parser.parse_args()
    site = args.site.resolve()
    database, = json.loads((site / "build-info.json").read_text(encoding="utf8"))["persistent_paths"]
    server = ThreadingHTTPServer(("127.0.0.1", 0), partial(Handler, directory=site))
    Thread(target=server.serve_forever, daemon=True).start()
    url = f"http://127.0.0.1:{server.server_port}/"
    report = {}
    try:
        with sync_playwright() as pw:
            browser = pw.chromium.launch(channel="chrome", args=["--enable-unsafe-swiftshader"])
            report["browser"] = browser.version
            context = browser.new_context(viewport={"width": 1920, "height": 1080})
            try:
                burst_and_close(context, url, database, report)
            except (AssertionError, PlaywrightError, RuntimeError):
                if context.pages:
                    with suppress(PlaywrightError):
                        diagnostic = context.pages[-1]
                        diagnostic.screenshot(path=args.report.with_suffix(".png"),timeout=5000)
                        report["last_game"] = diagnostic.evaluate("""() => {
                          const q=window.magicStoreWebQA; if(!q) return null; q.sample();
                          return {screen:q.screen, phase:q.case_phase, version:q.save_version,
                            progress:(window.r4perf||[]).slice(-20)};
                        }""")
                raise
            finally:
                context.close()
            legacy = browser.new_context(viewport={"width": 1920, "height": 1080}).new_page()
            legacy.goto(url + "build-info.json")
            fixture = Path(__file__).resolve().parents[1] / "fixtures/schema11_case_active.json"
            old = seed_old_save(legacy, database, fixture)
            open_door(legacy, url)
            click(legacy, "TitleMenu_continue")
            stable_click(legacy, "LoadSelectedSave")
            wait_until(legacy, "q.screen === 'consultation'", timeout=35_000)
            assert game_stamp(legacy)["id"] == old["save_id"]
            report["save_book_legacy_schema"] = old["schema_version"]
            browser.close()
            assert report["within_three_seconds"], report["oldest_lost_ms"]
    finally:
        server.shutdown()
        server.server_close()
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(json.dumps(report, indent=2), encoding="utf8")
    print(json.dumps(report), flush=True)


if __name__ == "__main__":
    main()