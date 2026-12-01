"""Exercise the exported fullscreen control in Chromium and save the real viewport."""
import argparse
from base64 import b64decode
from functools import partial
from http.server import ThreadingHTTPServer
from pathlib import Path
from threading import Thread

from playwright.sync_api import expect, sync_playwright

from web_audio_acceptance import QuietHandler


ENTER = "⛶ 全屏游玩"
EXIT = "退出全屏"
HINT = "全屏游玩更舒适"
FAILURE = "请点击页面右上角的 ⛶ 全屏"


class EmbedFixture(QuietHandler):
    frames = {
        "/embed/compact": (1276, 441, 'allowfullscreen'),
        "/embed/tall": (1276, 620, 'allowfullscreen'),
        "/embed/blocked": (1276, 441, "allow=\"fullscreen 'none'\""),
    }

    def do_GET(self):
        if self.path not in self.frames:
            try:
                super().do_GET()
            except (BrokenPipeError, ConnectionAbortedError, ConnectionResetError):
                pass
            return
        width, height, permissions = self.frames[self.path]
        body = f'''<!doctype html><meta charset="utf-8"><title>零点杂货铺嵌入验收</title>
          <style>body {{margin:0;min-height:100vh;display:grid;place-items:center;background:#293832}}
            iframe {{border:0;display:block}}</style>
          <iframe name="game" title="零点杂货铺" src="/index.html"
            width="{width}" height="{height}" {permissions}></iframe>'''.encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def embed(page, url, mode):
    page.goto(url + "embed/" + mode, wait_until="domcontentloaded")
    game = page.locator("iframe").element_handle().content_frame()
    game.wait_for_url("**/index.html", wait_until="commit")
    game.wait_for_function("window.self !== window.top")
    return game


def open_title(game):
    game.locator("#open-door").click(timeout=90_000)
    game.locator("#loading").wait_for(state="detached", timeout=90_000)


def canvas_box(game, name, *, actionable=False):
    return game.wait_for_function("""({name, actionable}) => {
        const qa = window.magicStoreWebQA;
        if (!qa) return false;
        qa.sample(name);
        if (!(qa.width > 0 && qa.height > 0) || (actionable && qa.x < 0)) return false;
        return {x: qa.x, y: qa.y, left: qa.left, top: qa.top, width: qa.width, height: qa.height};
    }""", arg={"name": name, "actionable": actionable}, timeout=45_000).json_value()


def canvas_click(page, game, name):
    box = canvas_box(game, name, actionable=True)
    origin = game.frame_element().bounding_box()
    page.mouse.move(origin["x"] + box["x"], origin["y"] + box["y"])
    # A newly shown canvas control can report its bounds before Godot finishes layout.
    game.evaluate("() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))")
    box = canvas_box(game, name, actionable=True)
    assert game.evaluate("([x,y]) => document.elementFromPoint(x,y).id === 'canvas'", [box["x"], box["y"]]), name
    origin = game.frame_element().bounding_box()
    page.mouse.click(origin["x"] + box["x"], origin["y"] + box["y"], delay=60)


def create_store(page, game):
    for name in ("TitleMenu_new", "TitleCreate", "CloseStoryNotes"):
        canvas_click(page, game, name)


def check_header(game, names):
    paper = game.locator("#fullscreen-toggle").evaluate("e => e.getBoundingClientRect().toJSON()")
    for name in names:
        target = canvas_box(game, name)
        separate = (target["left"] + target["width"] <= paper["left"] or paper["right"] <= target["left"] or
                    target["top"] + target["height"] <= paper["top"] or paper["bottom"] <= target["top"])
        assert separate, (name, paper, target)


def enter_fullscreen(page, game, button):
    button.click()
    game.wait_for_function("document.fullscreenElement === document.documentElement")
    page.wait_for_function("document.fullscreenElement === document.querySelector('iframe')")
    expect(button).to_have_text(EXIT)


def check_exit(page, game, button):
    game.wait_for_function("!document.fullscreenElement")
    page.wait_for_function("!document.fullscreenElement")
    expect(button).to_have_text(ENTER)


def accept(browser, url, report):
    context = browser.new_context(viewport={"width": 1396, "height": 561}, screen={"width": 1920, "height": 1080})
    context.add_init_script("""(() => {
        window.fullscreenHintTimes = [];
        new MutationObserver(rows => {
            if (!rows.some(row => row.target.id === 'fullscreen-hint')) return;
            const hidden = document.getElementById('fullscreen-hint').hidden;
            window.fullscreenHintTimes.push({hidden, time: performance.now()});
        }).observe(document, {subtree: true, attributes: true, attributeFilter: ['hidden']});
    })();""")
    page = context.new_page()
    chrome = context.new_cdp_session(page)
    game = embed(page, url, "compact")
    button = game.locator("#fullscreen-toggle")
    expect(button).to_be_visible()
    expect(button).to_have_text(ENTER)
    assert game.evaluate("[innerWidth, innerHeight]") == [1276, 441]
    hint = game.locator("#fullscreen-hint")
    expect(hint).to_be_hidden()
    expect(hint).to_have_text(HINT)
    assert hint.evaluate("node => getComputedStyle(node).animationDelay") == "3s"
    open_title(game)
    expect(hint).to_be_visible()
    image = chrome.send("Page.captureScreenshot", {"format": "png"})["data"]
    (report / "embedded-title-1276x441.png").write_bytes(b64decode(image))
    chrome.detach()
    check_header(game, ("TitleMenu_continue", "TitleMenu_new", "TitleMenu_settings", "TitleMenu_credits"))
    expect(hint).to_be_hidden(timeout=5_000)
    transition = game.evaluate("window.fullscreenHintTimes.slice(-2)")
    assert len(transition) == 2 and not transition[0]["hidden"] and transition[1]["hidden"], transition
    assert transition[1]["time"] - transition[0]["time"] >= 3000, transition
    canvas_click(page, game, "TitleMenu_settings")
    check_header(game, ("PublicSettings/CloseModal", "ClosePublicSettings"))
    close = canvas_box(game, "ClosePublicSettings")
    assert 0 < close["left"] < close["left"] + close["width"] < 1276
    assert 0 < close["top"] < close["top"] + close["height"] < 441
    game.locator("#canvas").screenshot(path=report / "embedded-settings-1276x441.png")
    canvas_click(page, game, "PublicSettings/CloseModal")
    game.wait_for_function("""() => {
        magicStoreWebQA.sample('ClosePublicSettings');
        return magicStoreWebQA.width === 0;
    }""")
    create_store(page, game)
    check_header(game, ("CompactDrawerClose",))
    canvas_click(page, game, "CompactDrawerClose")
    check_header(game, ("CompactHeaderMenu",))
    canvas_click(page, game, "CompactHeaderMenu")
    check_header(game, ("CompactMenuOptions",))
    page.screenshot(path=report / "embedded-menu-1276x441.png")
    canvas_click(page, game, "CompactHeaderMenu")
    print("Compact iframe: title hint, 3-second fade, menu hit target and spacing passed", flush=True)

    enter_fullscreen(page, game, button)
    page.screenshot(path=report / "embedded-fullscreen.png")
    page.keyboard.press("Escape")
    check_exit(page, game, button)
    page.screenshot(path=report / "embedded-escaped-1276x441.png")
    enter_fullscreen(page, game, button)
    button.click()
    check_exit(page, game, button)
    print("Iframe fullscreen: real page fullscreen and both Escape and button exit passed", flush=True)

    page.set_viewport_size({"width": 1396, "height": 740})
    game = embed(page, url, "tall")
    button = game.locator("#fullscreen-toggle")
    expect(button).to_be_visible()
    assert game.evaluate("[innerWidth, innerHeight]") == [1276, 620]
    open_title(game)
    expect(game.locator("#fullscreen-hint")).to_be_hidden()
    assert not game.evaluate("window.fullscreenHintTimes.some(event => !event.hidden)")
    create_store(page, game)
    check_header(game, ("OpenSaves", "OpenSettings", "OpenStoryNotes"))
    page.screenshot(path=report / "embedded-desktop-header-1276x620.png")
    canvas_click(page, game, "OpenSaves")
    progress = canvas_box(game, "SaveProgress")
    assert 0 < progress["left"] < progress["left"] + progress["width"] < 1276
    assert 0 < progress["top"] < progress["top"] + progress["height"] < 620
    game.locator("#canvas").screenshot(path=report / "embedded-save-book-1276x620.png")
    print("Tall iframe: embedding condition and separate desktop actions passed", flush=True)

    direct = context.new_page()
    direct.set_viewport_size({"width": 1910, "height": 700})
    direct.goto(url + "index.html", wait_until="domcontentloaded")
    assert direct.evaluate("window.self === window.top")
    button = direct.locator("#fullscreen-toggle")
    expect(button).to_be_hidden()
    open_title(direct)
    expect(direct.locator("#fullscreen-hint")).to_be_hidden()
    assert not direct.evaluate("window.fullscreenHintTimes.some(event => !event.hidden)")
    direct.screenshot(path=report / "standalone-title-1910x700.png")
    direct.set_viewport_size({"width": 1276, "height": 560})
    expect(button).to_be_hidden()
    direct.set_viewport_size({"width": 1276, "height": 559})
    expect(button).to_be_visible()
    expect(button).to_have_text(ENTER)
    direct.screenshot(path=report / "standalone-short-1276x559.png")
    button.click()
    direct.wait_for_function("document.fullscreenElement === document.documentElement")
    expect(button).to_have_text(EXIT)
    direct.keyboard.press("Escape")
    direct.wait_for_function("!document.fullscreenElement")
    expect(button).to_have_text(ENTER)
    print("Standalone: exact 560px boundary and shared once-only hint passed", flush=True)

    page.set_viewport_size({"width": 1396, "height": 561})
    game = embed(page, url, "blocked")
    game.get_by_role("button", name=ENTER).click()
    expect(game.locator("#fullscreen-fallback")).to_have_text(FAILURE)
    expect(game.locator("#fullscreen-fallback")).to_be_visible()
    assert game.evaluate("document.fullscreenElement === null")
    page.screenshot(path=report / "embedded-fullscreen-blocked.png")
    context.close()
    print("Blocked iframe: exact fallback message and inactive fullscreen passed", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("site", type=Path)
    parser.add_argument("report", type=Path)
    args = parser.parse_args()
    args.report.mkdir(parents=True, exist_ok=False)
    server = ThreadingHTTPServer(("127.0.0.1", 0), partial(EmbedFixture, directory=args.site.resolve()))
    Thread(target=server.serve_forever, daemon=True).start()
    try:
        with sync_playwright() as playwright:
            browser = playwright.chromium.launch(channel="chrome", args=["--enable-unsafe-swiftshader"])
            accept(browser, f"http://127.0.0.1:{server.server_port}/", args.report)
            browser.close()
    finally:
        server.shutdown()
        server.server_close()


if __name__ == "__main__":
    main()
