"""Exercise background tarot prefetch and time the first card on a real 5 Mbps connection."""
import argparse
from functools import partial
from http.server import ThreadingHTTPServer
import json
from pathlib import Path
import re
from threading import Thread

from playwright.sync_api import sync_playwright

from web_audio_acceptance import QuietHandler, errors_for, open_door, snapshot, wait_until
from web_oracle_acceptance import click, finish_questions


ORACLE = re.compile(r"/oracle-[0-9a-f]+\.pck$")


def enter_case(page):
    click(page, "ReadMorningLetters")
    if snapshot(page, "FrontPrimaryPaper")["x"] < 0:
        click(page, "DrawerBookmark")
    click(page, "FrontPrimaryPaper")
    wait_until(page, "q.screen === 'consultation'")
    finish_questions(page)


def arm_card_timer(page):
    page.evaluate("""() => {
      const canvas = document.getElementById('canvas');
      canvas.addEventListener('pointerdown', () => {
        window.testCardsPressed = performance.now();
      }, {capture:true, once:true});
      const poll = () => {
        const q = window.magicStoreWebQA;
        q.sample('CaseCard_2');
        if (q.x >= 0 && q.y >= 0 && window.testCardsPressed !== undefined) {
          window.testCardsUsable = performance.now();
        } else {
          requestAnimationFrame(poll);
        }
      };
      requestAnimationFrame(poll);
    }""")


def run_path(browser, url, report, mode):
    context = browser.new_context(viewport={"width": 1280, "height": 720})
    page = context.new_page()
    errors = errors_for(page)
    requests = []
    held = []
    oracle_requests = {}
    received = 0
    chrome = context.new_cdp_session(page)
    chrome.send("Network.enable")
    chrome.send("Network.setCacheDisabled", {"cacheDisabled": True})

    def network_request(event):
        if ORACLE.search(event["request"]["url"]):
            oracle_requests[event["requestId"]] = event["request"].get("initialPriority")

    def network_data(event):
        nonlocal received
        if event["requestId"] in oracle_requests:
            received += event["dataLength"]

    def route_oracle(route):
        if mode == "inflight":
            held.append(route)
        elif len(requests) <= 2:
            route.fulfill(status=503, body="test background failure")
        else:
            route.continue_()

    page.on("request", lambda req: requests.append(req.url) if ORACLE.search(req.url) else None)
    chrome.on("Network.requestWillBeSent", network_request)
    chrome.on("Network.dataReceived", network_data)
    if mode in ("inflight", "failed"):
        page.route(ORACLE, route_oracle)
    if mode == "5mbps":
        chrome.send("Network.emulateNetworkConditions", {
            "offline": False, "latency": 0,
            "downloadThroughput": 625000, "uploadThroughput": 625000,
        })

    try:
        open_door(page, url)
        assert not requests, "Oracle prefetch must wait for the interactive shop"
        click(page, "TitleMenu_new")
        click(page, "TitleCreate")
        click(page, "CloseStoryNotes")
        wait_until(page, "q.world === 'ready'", timeout=90_000)
        if mode == "cached":
            wait_until(page, "q.oracle === 'cached' && !q.pending_pack", timeout=60_000)
        if mode == "inflight":
            wait_until(page, "q.oracle === 'loading' && !q.pending_pack")
            assert len(held) == 1
        if mode == "failed":
            if len(requests) < 2:
                page.wait_for_event("response", predicate=lambda response: ORACLE.search(response.url)
                                    and len(requests) >= 2, timeout=60_000)
            wait_until(page, "q.oracle === 'queued' && !q.pending_pack", timeout=60_000)
            assert len(requests) == 2
        enter_case(page)
        before = snapshot(page)
        bytes_before_click = received
        assert snapshot(page, "CaseCard_2")["x"] < 0, "Cards were shown before entering the card step"
        arm_card_timer(page)
        click(page, "CaseFlowPrimary")
        if mode == "inflight":
            wait_until(page, "q.pending_pack === 'oracle' && q.oracle === 'loading'")
            assert len(requests) == 1 and len(held) == 1, "The card step must reuse the same background request"
            page.screenshot(path=report / "oracle-prefetch-waiting.png")
            held.pop().continue_()
        page.wait_for_function("window.testCardsUsable !== undefined", timeout=120_000)
        wait_ms = page.evaluate("window.testCardsUsable - window.testCardsPressed")
        assert wait_ms >= 0
        if mode == "5mbps":
            assert before["oracle"] in ("loading", "verifying", "cached"), before
        if mode == "cached":
            assert before["oracle"] == "cached", "The verified pack must stay unmounted until entry"
            assert wait_ms <= 1000, f"Cached oracle took {wait_ms:.1f} ms"
        assert len(requests) == (3 if mode == "failed" else 1), requests
        click(page, "CaseCard_2", y_offset=-70)
        wait_until(page, "q.revealed_count === 1 && q.oracle === 'ready'")
        assert not errors, dict(errors)
        page.screenshot(path=report / f"oracle-{mode}-flipped.png")
        return {"state_before_cards": before["oracle"], "bytes_before_cards": bytes_before_click,
                "wait_ms": wait_ms, "requests": len(requests),
                "initial_priorities": list(oracle_requests.values()), "first_card_flipped": True}
    finally:
        context.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("site", type=Path)
    parser.add_argument("report", type=Path)
    parser.add_argument("--mode", choices=("cached", "inflight", "failed", "5mbps"),
                        action="append", required=True)
    args = parser.parse_args()
    args.report.mkdir(parents=True, exist_ok=False)
    server = ThreadingHTTPServer(("127.0.0.1", 0), partial(QuietHandler, directory=args.site.resolve()))
    Thread(target=server.serve_forever, daemon=True).start()
    url = f"http://127.0.0.1:{server.server_port}/"
    try:
        with sync_playwright() as browsers:
            browser = browsers.chromium.launch(channel="chrome", args=["--enable-unsafe-swiftshader"])
            result = {"browser": browser.version}
            for mode in args.mode:
                result[mode] = run_path(browser, url, args.report, mode)
                (args.report / "state.json").write_text(json.dumps(result, indent=2), encoding="utf-8")
                print(mode, json.dumps(result[mode]), flush=True)
            browser.close()
    finally:
        server.shutdown()
        server.server_close()


if __name__ == "__main__":
    main()
