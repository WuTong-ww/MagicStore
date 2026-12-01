"""Exercise the first consultation, gathering scroll and blocked workshop action in Chrome."""
import argparse
from functools import partial
from http.server import ThreadingHTTPServer
import json
from pathlib import Path
from threading import Thread

from playwright.sync_api import sync_playwright

from web_audio_acceptance import QuietHandler, snapshot, wait_until
from web_oracle_acceptance import click as stable_click, finish_questions
from web_saveperf_acceptance import click, open_door


def sample(page, name):
    return page.evaluate("""name => {
      const q = window.magicStoreWebQA;
      q.sample(name);
      return {screen:q.screen, x:q.x, y:q.y, size:[q.width,q.height],
              visible:JSON.parse(q.visible_box), scroll:q.scroll_y,
              text:q.control_text, disabled:q.control_disabled,
              clock:q.clock_minutes, energy:q.energy};
    }""", name)


def touch(page, name):
    target = sample(page, name)
    box = target["visible"]
    assert len(box) == 4 and min(box[2:]) > 8, (name, target)
    page.touchscreen.tap(box[0] + box[2] / 2, box[1] + box[3] / 2)


def fully_visible(target):
    box = target["visible"]
    return len(box) == 4 and min(box[2:]) > 8 and all(
        visible >= full - 0.25 for visible, full in zip(box[2:], target["size"])
    )


def swipe_up(page, cdp, target):
    x, y, width, height = target["visible"]
    xy = {"x": x + width * 0.65, "y": y + height * 0.8, "id": 1}
    cdp.send("Input.dispatchTouchEvent", {"type": "touchStart", "touchPoints": [xy]})
    try:
        page.wait_for_timeout(70)
        for _ in range(12):
            xy["y"] -= height * 0.62 / 12
            cdp.send("Input.dispatchTouchEvent", {"type": "touchMove", "touchPoints": [xy]})
            page.wait_for_timeout(28)
    finally:
        cdp.send("Input.dispatchTouchEvent", {"type": "touchEnd", "touchPoints": []})


def start_first_case(page, url):
    open_door(page, url)
    click(page, "TitleMenu_new")
    stable_click(page, "TitleCreate")
    click(page, "CloseStoryNotes")
    click(page, "ReadMorningLetters")
    if not sample(page, "CloseShopAction")["visible"]:
        touch(page, "FrontDrawer/DrawerBookmark")
        page.wait_for_timeout(450)
    touch(page, "CloseShopAction")
    wait_until(page, """q.daily_phase === 'reception' &&
               (q.sample('CloseShopHint'), q.control_text.includes('位来客没接待'))""")
    if snapshot(page, "FrontPrimaryPaper")["x"] < 0:
        click(page, "DrawerBookmark")
    click(page, "FrontPrimaryPaper")
    wait_until(page, "q.screen === 'consultation'")
    finish_questions(page)
    stable_click(page, "CaseFlowPrimary")
    wait_until(page, "q.case_phase === 'cards' && q.oracle === 'ready'")
    if snapshot(page, "DismissCaseGuide")["x"] >= 0:
        stable_click(page, "DismissCaseGuide")
    for index, count in ((2, 1), (4, 2), (3, 3)):
        click(page, f"CaseCard_{index}", y_offset=-70)
        wait_until(page, f"q.revealed_count === {count}")
    assert sample(page, "CaseFlowPrimary")["screen"] == "consultation"


def capture(page, out, label):
    page.screenshot(path=out / f"{label}.png", scale="css")


def open_drawer(page, hotspot):
    wait_until(page, f"(q.sample('{hotspot}'), q.width > 8)")
    touch(page, hotspot)
    page.wait_for_timeout(600)


def check_gathering(page, cdp, out, size):
    touch(page, "Navigate_gathering")
    wait_until(page, "q.screen === 'gathering'")
    open_drawer(page, "Hotspot_basket")
    river = sample(page, "GatherRestriction_riverside")
    assert river["text"] == "正在接待客人，送走后再外出。", river
    assert sample(page, "GatherSite_riverside")["disabled"]
    touch(page, "GatherSite_riverside")
    wait_until(page, """(q.sample('OperationFeedbackText'), q.control_text ===
                         '正在接待客人，送走后再外出。' && q.width > 0)""")
    capture(page, out, f"gathering-{size}")
    record = {}
    for site, pages in (("railway_depot", ["LeftPageRoot"]), ("woodland_glade", ["RightPageRoot", "LeftPageRoot"])):
        name = f"GatherSite_{site}"
        entry = sample(page, name)
        record[name] = {"before": entry}
        for scroll_name in pages:
            scroller = sample(page, "SceneControls/"+scroll_name)
            if not scroller["visible"] or fully_visible(entry):
                continue
            for _ in range(4):
                swipe_up(page, cdp, scroller)
                entry = sample(page, name)
                if fully_visible(entry):
                    break
        record[name]["after"] = entry
        assert fully_visible(entry), record
    wait_until(page, "(q.sample('OperationFeedbackPaper'), q.width === 0)")
    capture(page, out, f"gathering-bottom-{size}")
    close_drawer(page)
    return record


def close_drawer(page):
    scope = "SceneControls/"
    folded = scope + "DrawerBookmark"
    expanded = scope + "CompactDrawerClose"
    touch(page, expanded if sample(page, expanded)["visible"] else folded)
    page.wait_for_timeout(500)


def check_workshop(page, out, size):
    touch(page, "Navigate_workshop")
    wait_until(page, "q.screen === 'workshop'")
    open_drawer(page, "Hotspot_workbench")
    touch(page, "CraftExperiment")
    reason = sample(page, "CraftExperimentRestriction")
    assert reason["text"] == "正在接待客人，送走后再做自由实验。" and fully_visible(reason), reason
    assert sample(page, "CraftExperiment")["disabled"]
    assert not sample(page, "CraftWindow")["visible"]
    wait_until(page, """(q.sample('OperationFeedbackText'), q.control_text ===
                         '正在接待客人，送走后再做自由实验。' && q.width > 0)""")
    assert not sample(page, "PurposeBadge_*")["visible"]
    assert sample(page, "ItemIcon")["visible"]
    capture(page, out, f"workshop-{size}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("export", type=Path)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    server = ThreadingHTTPServer(("127.0.0.1", 0), partial(QuietHandler, directory=args.export.resolve()))
    Thread(target=server.serve_forever, daemon=True).start()
    url = f"http://127.0.0.1:{server.server_port}/"
    try:
        with sync_playwright() as playwright:
            browser = playwright.chromium.launch(channel="chrome", args=["--enable-unsafe-swiftshader"])
            context = browser.new_context(viewport={"width":1280,"height":720}, has_touch=True)
            page = context.new_page()
            cdp = context.new_cdp_session(page)
            errors = []
            page.on("pageerror", lambda error: errors.append(str(error)))
            start_first_case(page, url)
            sample_state = sample(page, "CaseFlowPrimary")
            assert (sample_state["clock"], sample_state["energy"]) == (585, 85), sample_state
            report = {"state": sample_state, "chrome_errors": errors}
            for width, height in ((1280,529),(844,390)):
                size = f"{width}x{height}"
                page.set_viewport_size({"width":width,"height":height})
                page.wait_for_timeout(800)
                try:
                    report[size] = check_gathering(page, cdp, args.out, size)
                    check_workshop(page, args.out, size)
                finally:
                    capture(page, args.out, f"last-{size}")
                    (args.out / "report.json").write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
                close_drawer(page)
            assert not errors, errors
            context.close()
            browser.close()
    finally:
        server.shutdown()
        server.server_close()


if __name__ == "__main__":
    main()
