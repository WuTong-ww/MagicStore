"""Verify source text coverage and compact, correctly named runtime fonts."""

import unittest

from tools.fonts import subset_runtime as fonts


class RuntimeFontSubsets(unittest.TestCase):
    def test_all_required_unicode_values_map_to_real_glyphs(self):
        sets = fonts.character_sets()
        for name, required in sets.items():
            with self.subTest(font=name), fonts.TTFont(fonts.FONT_DIR / name) as face:
                cmap = face.getBestCmap()
                missing = required - {cp for cp, glyph in cmap.items() if face.getGlyphID(glyph) != 0}
                self.assertEqual(sorted(f"U+{cp:04X}" for cp in missing), [])
                self.assertEqual(len(cmap), len(required))
                self.assertEqual(face["name"].getDebugName(16), fonts.FAMILIES[name])

    def test_ascii_plus_standard_han_in_both_body_faces(self):
        symbols = set(map(ord, "余额：12，奇·龚……—")) | fonts.ASCII
        standard = fonts.TGH_FILE.read_text(encoding="utf-8").split()
        self.assertEqual(len(set("".join(standard))), 8105)
        for name in ("LXGWWenKai-Regular.ttf", "NotoSansSC.ttf"):
            with self.subTest(font=name), fonts.TTFont(fonts.FONT_DIR / name) as face:
                cmap = face.getBestCmap()
                self.assertTrue(set(map(ord, "".join(standard))).issubset(cmap))
                self.assertTrue(symbols.issubset(cmap))


if __name__ == "__main__":
    unittest.main()
