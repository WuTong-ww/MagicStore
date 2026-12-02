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


DEVICES = {"iphone14": (390, 844, 3), "pixel7": (412, 915, 2.625), "compact800": (360, 800, 2)}
WIDE_EMBED = (441, 1276, 1)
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
        self.width, self.height, self.dpr = device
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
        # Playwright's viewport-sized screenshot restores the portrait metrics
        # configured on the context. Capture the active CDP viewport directly.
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

    def expose(self, name, container, *, horizontal=False):
        target = self.wait("q.width > 0", name)
        rotated = self.frame.locator("#game-stage").get_attribute("data-rotated") is not None
        axis = int(horizontal == rotated)
        strip = self.wait("q.width > 0", container)["visible"]
        assert len(strip) == 4 and strip[axis + 2] > 35, (name, strip)
        for _ in range(15):
            visible = target["visible"]
            span = min(strip[axis + 2], target["bounds"][axis + 2])
            if len(visible) == 4 and min(visible[2:]) > 8 and visible[axis + 2] >= span - 1:
                return target
            bounds = target["bounds"]
            toward_end = point(bounds)[axis] > point(strip)[axis]
            distance = bounds[axis] - strip[axis]
            if toward_end:
                distance += bounds[axis + 2] - strip[axis + 2]
            travel = min(0.64, max(18, abs(distance) + 6) / strip[axis + 2])
            start = 0.82 if toward_end else 0.18
            end = start - travel if toward_end else start + travel
            origin = point(strip, x=start) if axis == 0 else point(strip, y=start)
            finish = point(strip, x=end) if axis == 0 else point(strip, y=end)
            self.swipe(origin, finish)
            self.pause(300)
            target = self.wait("q.width > 0", name)
        raise AssertionError((name, target))

    def tap_canvas(self, name, *, mouse=False, card=False, scroll=None):
        if card or scroll:
            target = self.expose(name, "CaseCardsScroll" if card else scroll, horizontal=card)
        else:
            target = self.wait("q.x >= 0", name)
        visible = target["visible"]
        assert len(visible) == 4 and min(visible[2:]) > 8, (name, target)
        location = point(visible, x=0.8 if card else 0.5)
        hit = self.frame.evaluate("([x,y]) => document.elementFromPoint(x,y)?.id", location)
        assert hit == "canvas", (name, location, hit)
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

    def consultation(self, *, capture_steps=False):
        self.tap_canvas("ReadMorningLetters")
        self.wait("q.daily_phase === 'reception'")
        self.tap_canvas("CompactDrawerClose")
        self.tap_canvas("FrontPrimaryPaper")
        self.wait("q.screen === 'consultation'")
        self.wait("q.width === 0", "ShellDock")
        if capture_steps:
            self.tap_canvas("CompactHeaderMenu")
            self.wait("q.x >= 0", "CompactNavigate_front")
            self.screenshot("case-menu")
            self.touch("Start", (self.height / 3, self.width / 2))
            self.pause(70)
            self.touch("End")
            self.wait("q.width === 0", "CompactMenuOptions")
        self.tap_canvas("CaseFlowPrimary")
        if capture_steps:
            self.expose("CaseQuestion_2", "CaseCompactLeft")
            self.screenshot("case-questions")
        for number, choice in enumerate((2, 1, 0), start=1):
            self.tap_canvas(f"CaseQuestion_{choice}", scroll="CaseCompactLeft")
            self.wait(f"q.question_round === {number}")
        self.tap_canvas("CaseFlowPrimary")
        self.wait("q.width === 0", "SeatedGuest")
        if capture_steps:
            self.wait("q.width > 0", "CaseGuideText")
            self.screenshot("case-first-tarot-guide")
        for number, card in enumerate((2, 4, 3), start=1):
            self.tap_canvas(f"CaseCard_{card}", card=True)
            self.wait(f"q.revealed_count === {number}")
        if capture_steps:
            self.wait("q.width === 0", "OperationFeedbackPaper", timeout=10_000)
            self.expose("CaseCard_4", "CaseCardsScroll", horizontal=True)
            self.screenshot("case-cards")
        self.tap_canvas("CaseFlowPrimary")
        self.wait("q.case_phase === 'deduction'")
        self.wait("q.width === 0", "SeatedGuest")

    def complete_case(self):
        materials = self.wait("true")["materials"]
        for index, slot in enumerate(materials["slots"]):
            evidence = next(i for i, slots in enumerate(materials["evidence"]) if slot in slots)
            self.tap_canvas(f"CaseEvidence_{evidence}", scroll="CaseEvidenceScroll")
            self.tap_canvas(f"CaseSlot_{index}/CaseSlotStatus", scroll="CaseNotebookSlotsScroll")
            self.wait(f"JSON.parse(q.case_materials).attached[{index}] === 1")
        self.wait("q.width === 0", "OperationFeedbackPaper", timeout=10_000)
        self.screenshot("case-deduction")
        for index in range(len(materials["slots"])):
            self.tap_canvas(f"CaseSlot_{index}/CaseAnswer_0", scroll="CaseNotebookSlotsScroll")
        self.tap_canvas("CaseFlowPrimary")
        self.tap_canvas("CaseAdvicePaper_2", scroll="CaseFlowPageScroll")
        self.wait("q.x >= 0", "CaseFlowPrimary")
        self.wait("q.width === 0", "OperationFeedbackPaper", timeout=10_000)
        self.screenshot("case-closing")
        self.tap_canvas("CaseFlowPrimary")
        self.wait("q.case_phase === 'closed'")
        self.wait("q.width > 0", "ShellDock")
        self.screenshot("case-result")

    def wide_embed(self):
        self.dimensions(self.height, self.width, False)
        self.open_title()
        self.create_store(mouse=True)
        self.consultation(capture_steps=True)
        self.complete_case()
        assert not self.errors, self.errors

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
        self.screenshot("fullscreen-landscape")
        self.consultation(capture_steps=True)
        self.complete_case()
        version = self.wait("true")["version"]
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
    scenarios = ("fullscreen", *DEVICES, "wide-embed")
    parser.add_argument("--scenario", choices=("all", *scenarios), default="all")
    parser.add_argument("--fullscreen-device", choices=DEVICES, default="iphone14")
    args = parser.parse_args()
    server = ThreadingHTTPServer(("127.0.0.1", 0), partial(MobileEmbed, directory=args.site.resolve()))
    Thread(target=server.serve_forever, daemon=True).start()
    try:
        with sync_playwright() as playwright:
            browser = playwright.chromium.launch(channel="chrome", args=["--enable-unsafe-swiftshader"])
            for scenario in scenarios:
                if args.scenario not in ("all", scenario):
                    continue
                is_wide_embed = scenario == "wide-embed"
                key = args.fullscreen_device if scenario == "fullscreen" else scenario
                device = WIDE_EMBED if is_wide_embed else DEVICES[key]
                width, height, dpr = device
                size = {"width": height, "height": width} if is_wide_embed else {"width": width, "height": height}
                context = browser.new_context(viewport=size, screen=size, device_scale_factor=dpr,
                                              has_touch=True, is_mobile=not is_wide_embed)
                folder = args.report / scenario
                folder.mkdir(parents=True, exist_ok=False)
                route = "allowed" if scenario in ("fullscreen", "wide-embed") else "blocked"
                game = MobileGame(context, f"http://127.0.0.1:{server.server_port}/{route}", folder, device)
                try:
                    if scenario == "fullscreen":
                        game.fullscreen()
                    elif is_wide_embed:
                        game.wide_embed()
                    else:
                        game.fallback()
                except Exception:
                    game.screenshot("failure")
                    raise
                context.close()
                print(f"Mobile landscape {scenario} passed", flush=True)
            browser.close()
    finally:
        server.shutdown()
        server.server_close()


if __name__ == "__main__":
    main()
