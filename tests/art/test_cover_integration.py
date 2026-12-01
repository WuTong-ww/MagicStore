"""Cover provenance, public copying and loading parameters through real builders."""
import copy
import hashlib

import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
from fontTools.pens.recordingPen import DecomposingRecordingPen
from fontTools.ttLib import TTFont
from PIL import Image, ImageChops

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
import web_build
import web_cover
from art import cover_provenance as cover


class CoverIntegrationTests(unittest.TestCase):
    def setUp(self):
        self.manifest = json.loads((ROOT / "assets/ART_ASSET_MANIFEST.json").read_text("utf-8"))
        self.catalog = json.loads((ROOT / cover.CATALOG).read_text("utf-8"))
        self.typography = json.loads((ROOT / "data/ui/cover_typography.json").read_text("utf-8"))
        self.title = json.loads((ROOT / "data/ui/title.json").read_text("utf-8"))

    def test_complete_source_catalog_and_runtime_copy(self):
        rows = cover.validate(ROOT, self.manifest)
        self.assertEqual(len(rows), 68)
        self.assertEqual(len({row["path"] for row in rows}), len(rows))
        source = ROOT / "assets/cover/key_art_b_2560x1440.webp"
        self.assertEqual((ROOT / cover.RUNTIME).read_bytes(), source.read_bytes())
        self.assertLess(len((ROOT / "assets/ART_ASSET_MANIFEST.json").read_bytes()) + 94, 500000)

    def test_checksum_and_semantic_corruption_are_rejected(self):
        changed = copy.deepcopy(self.manifest)
        changed["cover_catalog"]["sha256"] = "0" * 64
        with self.assertRaisesRegex(ValueError, "checksum"):
            cover.validate(ROOT, changed)
        for mutation in ("version", "extra", "missing", "duplicate", "dimension", "recipe", "prompt"):
            value = copy.deepcopy(self.catalog)
            if mutation == "version":
                value["version"] = True
            elif mutation == "extra":
                value["unexpected"] = True
            elif mutation == "missing":
                value["assets"].pop()
            elif mutation == "duplicate":
                value["assets"].append(copy.deepcopy(value["assets"][0]))
            elif mutation == "dimension":
                value["assets"][0]["dim"][0] = True
            elif mutation == "recipe":
                value["assets"][0]["recipe"] = "unregistered"
            else:
                value["generation"]["b"]["prompt"] += " changed"
            with self.subTest(mutation=mutation), patch.object(cover.json, "loads", side_effect=[value,self.typography,self.title]), self.assertRaises(ValueError):
                cover.validate(ROOT, self.manifest)

    def test_runtime_calligraphy_preserves_the_supplied_outlines(self):
        copy = self.title["copy"]
        faces = [
            ("ZhiMangXing-Regular.ttf", copy["title"], "644e0cae9b40f0b10ab729a01bd32032e3973bac22be3dccae01bf6ae7fde969"),
            ("LongCang-Regular.ttf", copy["subtitle"], "e5bf2c3f24ef2327c6f136d8f73e2f9dfdf44896fdbeb35a9515f44777bb91bc"),
        ]
        for name, text, original_sha in faces:
            source = ROOT / "assets/cover/fonts" / name
            self.assertEqual(hashlib.sha256(source.read_bytes()).hexdigest(), original_sha, name)
            with self.subTest(font=name), TTFont(source) as original, \
                    TTFont(ROOT / "assets/fonts" / name) as runtime:
                source_glyphs = original.getGlyphSet()
                runtime_glyphs = runtime.getGlyphSet()
                for char in set(text):
                    original_name = original.getBestCmap()[ord(char)]
                    runtime_name = runtime.getBestCmap()[ord(char)]
                    original_pen = DecomposingRecordingPen(source_glyphs)
                    runtime_pen = DecomposingRecordingPen(runtime_glyphs)
                    source_glyphs[original_name].draw(original_pen)
                    runtime_glyphs[runtime_name].draw(runtime_pen)
                    self.assertEqual(runtime_pen.value, original_pen.value, char)
                    self.assertEqual(runtime_glyphs[runtime_name].width, source_glyphs[original_name].width, char)

    def test_composition_checksums_survive_git_lf_normalization(self):
        for field in ("script", "layout", "typography", "processor"):
            composition = self.catalog["composition"]
            canonical = (ROOT / composition[field]).read_bytes().replace(b"\r\n", b"\n")
            self.assertEqual(hashlib.sha256(canonical).hexdigest(), composition[field+"_sha256"])
        canonical = (ROOT / cover.CATALOG).read_bytes().replace(b"\r\n", b"\n")
        self.assertEqual(hashlib.sha256(canonical).hexdigest(), self.manifest["cover_catalog"]["sha256"], "catalog checksum must survive Git LF normalization")

    def test_favicons_are_exact_resizes_of_the_single_character_master(self):
        with Image.open(ROOT / self.catalog["composition"]["favicon_source"]) as source:
            for name, dimensions in cover.ICONS.items():
                with Image.open(ROOT / name) as image:
                    self.assertEqual(list(image.size), dimensions)
                    expected = source.resize(tuple(dimensions), Image.Resampling.LANCZOS)
                    self.assertIsNone(ImageChops.difference(image, expected).getbbox())

    def test_loading_config_rejects_unknown_or_unsafe_values(self):
        config = web_cover.load_config()
        self.assertTrue(web_cover.valid(config))
        for mutation in ("version", "extra", "source", "icon", "color", "height", "position"):
            value = copy.deepcopy(config)
            if mutation == "version":
                value["version"] = True
            elif mutation == "extra":
                value["unexpected"] = 1
            elif mutation == "source":
                value["images"][0] = "../private.png"
            elif mutation == "icon":
                value["icons"][0] = {}
            elif mutation == "color":
                value["layout"]["fill_color"] = "url(private)"
            elif mutation == "height":
                value["layout"]["progress_height_px"] = True
            else:
                value["layout"]["object_position"] = "center"
            with self.subTest(mutation=mutation):
                self.assertFalse(web_cover.valid(value))

    def test_shell_uses_channel_specific_share_image_and_three_icons(self):
        template = (ROOT / "web/shell.html").read_text("utf-8")
        for variant, suffix in (("preview", "preview/"), ("main", "")):
            shell = web_cover.shell_values(template, variant)
            self.assertNotIn("$R4_", shell)
            self.assertIn("https://wutong-ww.github.io/MagicStore/" + suffix + "capsule_1200x630.png", shell)
            self.assertIn("object-fit:cover", shell)
            self.assertIn("bottom:20vh", shell)
            self.assertIn("object-position:left top", shell)
            self.assertIn("@media (max-height:625px)", shell)
            for name in cover.ICONS:
                self.assertIn(Path(name).name, shell)

    def test_public_builder_keeps_runtime_cover_and_verified_loading_thumbnail(self):
        refs = web_build.references(ROOT)
        for name in ("assets/cover/loading_1920x1080.webp", "assets/cover/fonts/ZhiMangXing-Regular.ttf", "web/icons/favicon-32.png"):
            self.assertTrue(web_build.excluded(Path(name), True, refs, False))
        for name in (cover.RUNTIME, "assets/fonts/ZhiMangXing-Regular.ttf"):
            self.assertFalse(web_build.excluded(Path(name), True, refs, False))
        temporary_root = ROOT / ".tools/r4-cover/py-tests"
        temporary_root.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=temporary_root) as directory:
            web_cover.copy_public_files(Path(directory))
            expected = web_cover.load_config()["images"] + web_cover.load_config()["icons"] + ["web/loading-small.webp"]
            self.assertEqual({p.name for p in Path(directory).iterdir()}, {Path(name).name for name in expected})
            for name in expected:
                self.assertEqual((Path(directory) / Path(name).name).read_bytes(), (ROOT / name).read_bytes())
            self.assertLessEqual((Path(directory) / "loading-small.webp").stat().st_size, 150_000)


if __name__ == "__main__":
    unittest.main()
