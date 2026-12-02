import sys
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))

from web_pack_split import _core_sources, _group_for


class FirstLoadPacks(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.required = _core_sources(ROOT)

    def group(self, source):
        return _group_for(source, self.required)

    def test_title_front_and_the_waiting_portrait_stay_in_core(self):
        for source in (
            "assets/ui/cover.webp",
            "assets/generated_scenes/runtime/v3_final/S02/day/v3r3/C.png",
            "assets/fonts/LXGWWenKai-Regular.ttf",
            "assets/portraits/npc_lin_neutral.png",
            "assets/generated_scenes/runtime/v3_final/S03/day/v3r3_subset/B_all.png",
        ):
            with self.subTest(source=source):
                self.assertEqual(self.group(source), "core")

    def test_oracle_faces_wait_for_oracle_even_for_the_first_case(self):
        for name in ("lovers", "fool", "world", "star", "cups_6", "swords_2"):
            with self.subTest(card=name):
                self.assertEqual(self.group(f"assets/oracle/rws/{name}.webp"), "oracle")

    def test_original_paths_are_used_for_deferred_consultation_resources(self):
        for source in (
            "assets/generated_scenes/runtime/v3_final/S03/night/v3r3_subset/B_all.png",
            "assets/portraits/npc_lin_hesitant.png",
            "assets/fonts/LXGWWenKai-WebFull.ttf",
            "assets/ui/material_v3/paper_blue.png",
            "assets/ui/material_v3/tag_lilac.png",
        ):
            with self.subTest(source=source):
                self.assertEqual(self.group(source), "world")
                self.assertEqual(self.group(source + ".import"), "world")


if __name__ == "__main__":
    unittest.main()
