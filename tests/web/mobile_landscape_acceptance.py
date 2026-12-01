"""Check fullscreen and rotated Godot touch input in Chrome's mobile viewports."""
import argparse
from base64 import b64decode
from functools import partial
from http.server import ThreadingHTTPServer
import json
from pathlib import Path
from threading import Thread

from playwright.sync_api import expect, sync_playwright

from web_audio_acceptance import QuietHandler


DEVICES = {"iphone14": (390, 844, 3), "pixel7": (412, 915, 2.625)}
OFFER = "点这里全屏，然后把手机横过来"
ENTER = "⛶ 全屏横屏游玩"
ROTATE = "请把手机横着拿"
READY = 120_000


class MobileEmbed(QuietHandler):
    def do_GET(self):
        if self.path == "/favicon.ico":
            self.send_response(204)
            self.end_headers()
            return
        if self.path not in ("/allowed", "/blocked"):
            try:
                super().do_GET()
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        permission = "allowfullscreen" if self.path == "/allowed" else 'allow="fullscreen \'none\'"'
        body = f'''<!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
<style>body{{margin:0}}iframe{{display:block;border:0;width:100vw;height:100dvh}}</style>
<iframe name="game" src="/index.html" {permission}></iframe>'''.encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def point(box, x=0.5, y=0.5):
    return (box[0] + x * box[2], box[1] + y * box[3])


class MobileGame:
    def __init__(self, context, url, report, device):
        self.page = context.new_page()
        self.cdp = context.new_cdp_session(self.page)
        self.report = report
        self.width, self.height, self.dpr = DEVICES[device]
        self.errors = []
        self.page.on("pageerror", lambda error: self.errors.append(str(error)))
        self.page.add_init_script("""(() => {
          window.orientationCalls = [];
          ScreenOrientation.prototype.lock = function (direction) {
            orientationCalls.push([direction, document.fullscreenElement === document.documentElement]);
            return Promise.reject(new Error("Rotation lock unavailable in this browser fixture"));
          };
          ScreenOrientation.prototype.unlock = function () { orientationCalls.push(["unlock"]); };
        })()""")
        self.page.goto(url, wait_until="domcontentloaded", timeout=READY)
        self.frame = self.page.locator("iframe").element_handle().content_frame()
        self.frame.wait_for_url("**/index.html", wait_until="commit")
        self.enter = self.frame.locator("#landscape-enter")
        self.instruction = self.frame.locator("#landscape-instruction")
        self.toolbar = self.frame.locator("#fullscreen-toggle")

    def resize(self, width, height):
        landscape = width > height
        self.cdp.send("Emulation.setDeviceMetricsOverride", {
            "width": width, "height": height, "screenWidth": width, "screenHeight": height,
            "mobile": True, "deviceScaleFactor": self.dpr,
            "screenOrientation": {"type": "landscapePrimary" if landscape else "portraitPrimary",
                                  "angle": 90 if landscape else 0},
        })

    def dimensions(self, width, height, turned):
        self.frame.wait_for_function("""({width,height,turned}) => {
          const canvas = document.querySelector('#canvas'), box = canvas.getBoundingClientRect();
          return canvas.parentElement.hasAttribute('data-rotated') === turned &&
            canvas.clientWidth === width && canvas.clientHeight === height &&
            canvas.width === Math.floor(width * devicePixelRatio) &&
            canvas.height === Math.floor(height * devicePixelRatio) &&
            Math.abs(box.width - (turned ? height : width)) < 1 &&
            Math.abs(box.height - (turned ? width : height)) < 1;
        }""", arg={"width": width, "height": height, "turned": turned})

    def screenshot(self, name):
        capture = self.cdp.send("Page.captureScreenshot", {"format": "png", "captureBeyondViewport": False})
        (self.report / f"{name}.png").write_bytes(b64decode(capture["data"]))

    def position_on_page(self, location):
        embed = self.frame.frame_element().bounding_box()
        return (location[0] + embed["x"], location[1] + embed["y"])

    def touch(self, kind, location=None):
        touches = []
        if location is not None:
            x, y = self.position_on_page(location)
            touches.append({"x": x, "y": y, "id": 1})
        self.cdp.send("Input.dispatchTouchEvent", {"type": "touch" + kind, "touchPoints": touches})

    def pause(self, ms):
        self.frame.evaluate("(ms) => new Promise(resolve => setTimeout(resolve, ms))", ms)

    def swipe(self, start, finish, verify_drag=False):
        self.touch("Start", start)
        self.pause(70)
        try:
            for step in range(1, 13):
                current = tuple(a + (b - a) * step / 12 for a, b in zip(start, finish))
                self.touch("Move", current)
                self.pause(30)
            if verify_drag:
                self.wait("q.dragging", timeout=5_000)
                self.screenshot("evidence-drag")
        finally:
            self.touch("End")

    def wait(self, condition, name=None, timeout=READY):
        return self.frame.wait_for_function(f"""name => {{
          const q = window.magicStoreWebQA;
          if (!q) return false;
          if (name === null) q.sample(); else q.sample(name);
          return ({condition}) ? {{
            screen:q.screen, version:q.state_version, visible:JSON.parse(q.visible_box),
            bounds:[q.left,q.top,q.width,q.height], scroll:q.scroll_y,
            materials:JSON.parse(q.case_materials)
          }} : false;
        }}""", arg=name, timeout=timeout, polling=70).json_value()

    def open_title(self):
        self.frame.locator("#open-door").tap(timeout=READY)
        self.frame.locator("#loading").wait_for(state="detached", timeout=READY)
        self.wait("true")
        self.frame.evaluate("""() => {
          window.beforeResize = {canvas:document.querySelector('#canvas'), time:performance.timeOrigin};
        }""")

    def assert_same_game(self, version):
        assert self.wait("true")["version"] == version
        assert self.frame.evaluate("""beforeResize.canvas === document.querySelector('#canvas') &&
                                     beforeResize.time === performance.timeOrigin""")

    def tap_canvas(self, name, *, mouse=False, card=False):
        target = self.wait("q.x >= 0", name)
        if card:
            for _ in range(6):
                if target["visible"][2] > 12 and target["visible"][3] > 12:
                    break
                strip = self.wait("q.width > 0", "CaseCardsScroll")["visible"]
                assert len(strip) == 4 and strip[3] > 35, strip
                toward_end = point(target["bounds"])[1] > point(strip)[1]
                start, end = (0.8, 0.2) if toward_end else (0.2, 0.8)
                self.swipe(point(strip, y=start), point(strip, y=end))
                self.pause(400)
                target = self.wait("q.x >= 0", name)
        visible = target["visible"]
        assert len(visible) == 4 and min(visible[2:]) > 8, (name, target)
        location = point(visible, x=0.8 if card else 0.5)
        assert self.frame.evaluate("([x,y]) => document.elementFromPoint(x,y)?.id === 'canvas'", location), name
        if mouse:
            self.page.mouse.click(*self.position_on_page(location), delay=70)
        else:
            self.touch("Start", location)
            self.pause(70)
            self.touch("End")
        self.pause(230)

    def create_store(self, mouse=False):
        self.tap_canvas("TitleMenu_new", mouse=mouse)
        self.tap_canvas("TitleCreate")
        self.tap_canvas("CloseStoryNotes")
        self.wait("q.screen === 'front' && q.daily_phase === 'morning' && q.state_version > 0")

    def assert_portrait_offer(self):
        expect(self.enter).to_have_text(ENTER)
        expect(self.enter).to_be_visible()
        expect(self.instruction).to_have_text(OFFER)
        box = self.frame.locator("#landscape-prompt").bounding_box()
        assert abs(box["x"] + box["width"] / 2 - self.width / 2) < 1
        assert abs(box["y"] + box["height"] / 2 - self.height / 2) < 1

    def consultation(self):
        self.tap_canvas("ReadMorningLetters")
        self.wait("q.daily_phase === 'reception'")
        self.tap_canvas("CompactDrawerClose")
        self.tap_canvas("FrontPrimaryPaper")
        self.wait("q.screen === 'consultation'")
        self.tap_canvas("CaseFlowPrimary")
        for number in range(1, 4):
            self.tap_canvas("CaseQuestion_0")
            self.wait(f"q.question_round === {number}")
        self.tap_canvas("CaseFlowPrimary")
        for number, card in enumerate((2, 4, 3), start=1):
            self.tap_canvas(f"CaseCard_{card}", card=True)
            self.wait(f"q.revealed_count === {number}")
        self.tap_canvas("CaseFlowPrimary")
        self.wait("q.case_phase === 'deduction'")

    def drag_and_scroll(self):
        before = self.wait("true")
        materials = before["materials"]
        evidence = next(index for index, slots in enumerate(materials["evidence"])
                        if materials["slots"][0] in slots)
        token = self.wait("q.width > 0", f"CaseEvidence_{evidence}")["visible"]
        slot = self.wait("q.width > 0", "CaseSlot_0")["visible"]
        assert min(token[2:]) > 18 and min(slot[2:]) > 18, (token, slot)
        self.screenshot("rotation-deduction")
        self.swipe(point(token), point(slot, x=0.76), verify_drag=True)
        attached = self.wait("JSON.parse(q.case_materials).attached[0] === 1 && "
                             f"q.state_version > {before['version']}", timeout=12_000)
        paper = self.wait("q.width > 0", "CaseNotebookSlotsScroll")
        self.swipe(point(paper["visible"], x=0.17), point(paper["visible"], x=0.83))
        scrolled = self.wait(f"q.scroll_y > {paper['scroll']}", "CaseNotebookSlotsScroll", timeout=9_000)
        assert scrolled["version"] == attached["version"]
        self.screenshot("rotated-paper-scrolled")

    def fallback(self):
        self.dimensions(self.width, self.height, False)
        self.assert_portrait_offer()
        self.screenshot("portrait-loading")
        assert not self.frame.evaluate("document.fullscreenEnabled")
        self.enter.tap()
        self.dimensions(self.height, self.width, True)
        expect(self.toolbar).to_have_text("退出旋转")
        expect(self.frame.locator("#rotation-hint")).to_have_text(ROTATE)
        expect(self.frame.locator("#rotation-hint")).to_be_visible()
        assert self.frame.evaluate("orientationCalls.length === 0 && !document.fullscreenElement")
        self.screenshot("rotation-loading")
        self.open_title()
        self.toolbar.tap()
        self.dimensions(self.width, self.height, False)
        self.assert_portrait_offer()
        self.screenshot("portrait-game")
        self.assert_same_game(0)
        self.enter.tap()
        self.dimensions(self.height, self.width, True)
        self.create_store(mouse=True)
        self.consultation()
        self.drag_and_scroll()
        version = self.wait("true")["version"]
        self.toolbar.tap()
        self.dimensions(self.width, self.height, False)
        self.assert_same_game(version)
        assert self.wait("true")["screen"] == "consultation"
        assert not self.errors, self.errors

    def fullscreen(self):
        self.assert_portrait_offer()
        self.enter.tap()
        self.frame.wait_for_function("document.fullscreenElement === document.documentElement")
        self.page.wait_for_function("document.fullscreenElement === document.querySelector('iframe')")
        self.frame.wait_for_function("orientationCalls.length === 1")
        assert self.frame.evaluate("orientationCalls") == [["landscape", True]]
        expect(self.instruction).to_have_text("请把手机横过来")
        expect(self.instruction).to_be_visible()
        expect(self.enter).to_be_hidden()
        self.screenshot("fullscreen-wait")
        self.resize(self.height, self.width)
        self.dimensions(self.height, self.width, False)
        expect(self.instruction).to_be_hidden()
        self.open_title()
        self.create_store()
        version = self.wait("true")["version"]
        self.screenshot("fullscreen-landscape")
        self.toolbar.tap()
        self.frame.wait_for_function("!document.fullscreenElement")
        self.page.wait_for_function("!document.fullscreenElement")
        self.frame.wait_for_function("orientationCalls.length === 2")
        assert self.frame.evaluate("orientationCalls") == [["landscape", True], ["unlock"]]
        self.resize(self.width, self.height)
        self.dimensions(self.width, self.height, False)
        self.assert_portrait_offer()
        self.assert_same_game(version)
        self.resize(500, self.height)
        expect(self.enter).to_be_hidden()
        self.resize(499, self.height)
        expect(self.enter).to_be_visible()
        assert not self.errors, self.errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("site", type=Path)
    parser.add_argument("report", type=Path)
    parser.add_argument("--scenario", choices=("all", "fullscreen", *DEVICES), default="all")
    args = parser.parse_args()
    server = ThreadingHTTPServer(("127.0.0.1", 0), partial(MobileEmbed, directory=args.site.resolve()))
    Thread(target=server.serve_forever, daemon=True).start()
    try:
        with sync_playwright() as playwright:
            browser = playwright.chromium.launch(channel="chrome", args=["--enable-unsafe-swiftshader"])
            for scenario in ("fullscreen", *DEVICES):
                if args.scenario not in ("all", scenario):
                    continue
                device = "iphone14" if scenario == "fullscreen" else scenario
                width, height, dpr = DEVICES[device]
                size = {"width": width, "height": height}
                context = browser.new_context(viewport=size, screen=size, device_scale_factor=dpr,
                                              has_touch=True, is_mobile=True)
                folder = args.report / scenario
                folder.mkdir(parents=True, exist_ok=False)
                route = "allowed" if scenario == "fullscreen" else "blocked"
                game = MobileGame(context, f"http://127.0.0.1:{server.server_port}/{route}", folder, device)
                if scenario == "fullscreen":
                    game.fullscreen()
                else:
                    game.fallback()
                context.close()
                print(f"Mobile landscape {scenario} passed", flush=True)
            browser.close()
    finally:
        server.shutdown()
        server.server_close()


if __name__ == "__main__":
    main()
