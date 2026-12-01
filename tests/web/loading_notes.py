"""Exercise the rendered loading notebook in Chromium, independently of Godot downloads."""
from pathlib import Path
import json
import re
import sys
import unittest

from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
import web_build

CANONICAL = json.loads((ROOT / "data/story/notes.json").read_text(encoding="utf8"))["pages"]


class LoadingNotes(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        copy = json.loads((ROOT / "web/copy.json").read_text(encoding="utf8"))
        template = (ROOT / "web/shell.html").read_text(encoding="utf8")
        shell = web_build.render_loading_shell(template, copy, "preview", "github")
        # Leave the actual note player and styles in place. The engine is tested separately.
        cls.shell = re.sub(r"<script\b(?![^>]*\bid=\"loading-notes-script\")[^>]*>.*?</script>",
                           "", shell, flags=re.DOTALL)
        cls.playwright = sync_playwright().start()
        cls.addClassCleanup(cls.playwright.stop)
        cls.browser = cls.playwright.chromium.launch(channel="chrome")
        cls.addClassCleanup(cls.browser.close)

    def open_shell(self, width=1280, height=720, motion="reduce"):
        page = self.browser.new_page(viewport={"width": width, "height": height}, reduced_motion=motion)
        self.addCleanup(page.close)
        page.clock.install(time="2026-12-01T00:00:00Z")
        page.clock.pause_at("2026-12-01T00:00:01Z")
        page.set_content(self.shell)
        return page

    def assert_current(self, page, number):
        visible = page.locator("[data-note-page]:visible")
        self.assertEqual(visible.count(), 1)
        self.assertEqual(visible.get_attribute("data-note-page"), str(number))
        self.assertIsNone(visible.get_attribute("aria-hidden"))

    def test_all_four_pages_use_complete_canonical_copy_in_order(self):
        page = self.open_shell()
        notes = page.locator("[data-note-page]")
        self.assertEqual(notes.count(), 4)
        for number, card in enumerate(notes.all(), start=1):
            expected = CANONICAL[f"note_{number}"]
            self.assertEqual(card.get_attribute("data-note-page"), str(number))
            self.assertEqual(card.locator("h2").text_content(), expected["title"])
            self.assertEqual(card.locator("p").all_text_contents(), expected["text"].split("\n\n"))
        self.assert_current(page, 1)

    def test_timer_advances_after_six_seconds_and_wraps(self):
        page = self.open_shell()
        self.assert_current(page, 1)
        page.clock.run_for(5999)
        self.assert_current(page, 1)
        page.clock.run_for(1)
        self.assert_current(page, 2)
        page.clock.run_for(6000)
        self.assert_current(page, 3)
        page.clock.run_for(6000)
        self.assert_current(page, 4)
        page.clock.run_for(6000)
        self.assert_current(page, 1)

    def test_click_restarts_timer_and_keyboard_advances_while_focused(self):
        page = self.open_shell()
        next_page = page.locator("#next-note")
        self.assertEqual(next_page.count(), 1)
        page.clock.run_for(4000)
        next_page.dispatch_event("click")
        self.assert_current(page, 2)
        page.clock.run_for(5999)
        self.assert_current(page, 2)
        page.clock.run_for(1)
        self.assert_current(page, 3)
        next_page.focus()
        page.keyboard.press("Enter")
        self.assert_current(page, 4)
        page.clock.run_for(6500)
        self.assert_current(page, 4)
        page.keyboard.press("Space")
        self.assert_current(page, 1)

    def test_page_turns_keep_the_progress_and_door_in_place(self):
        for width, height in ((1280, 720), (1920, 1080), (1280, 529), (1276, 441), (844, 390), (390, 844)):
            with self.subTest(width=width, height=height):
                page = self.open_shell(width, height)
                next_page = page.locator("#next-note")
                self.assertEqual(next_page.count(), 1)
                self.assertTrue(page.locator("#status").is_visible())
                self.assertTrue(page.locator("#progress").is_visible())
                self.assertTrue(page.locator("#open-door").is_visible())
                self.assertEqual(page.locator("#open-door").get_attribute("data-lighting"), "正在点灯…")
                page.locator("#progress-text").evaluate("node => { node.textContent = '0.0 / 15.8 MB'; }")
                paper = page.locator("#paper")
                self.assertTrue(paper.evaluate("node => node.scrollHeight <= node.clientHeight + 1"))
                initial_boxes = [page.locator(f"#{name}").bounding_box()
                                 for name in ("paper", "progress", "open-door")]
                for number in range(2, 5):
                    next_page.dispatch_event("click")
                    self.assert_current(page, number)
                    self.assertEqual([page.locator(f"#{name}").bounding_box()
                                      for name in ("paper", "progress", "open-door")], initial_boxes)

    def test_page_turn_animation_respects_reduced_motion(self):
        for motion, animated in (("no-preference", True), ("reduce", False)):
            with self.subTest(motion=motion):
                page = self.open_shell(motion=motion)
                next_page = page.locator("#next-note")
                self.assertEqual(next_page.count(), 1)
                next_page.dispatch_event("click")
                name = page.locator("[data-note-page]:visible").evaluate(
                    "page => getComputedStyle(page).animationName"
                )
                self.assertEqual(name != "none", animated)


if __name__ == "__main__":
    unittest.main()
