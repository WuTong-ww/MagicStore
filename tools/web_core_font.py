"""Stage a compact startup font while preserving the full web font in world."""
from pathlib import Path
import shutil

from fontTools import subset
from fontTools.ttLib import TTFont

REGULAR = Path("assets/fonts/LXGWWenKai-Regular.ttf")
DEFERRED = REGULAR.with_name("LXGWWenKai-WebFull.ttf")


def startup_codepoints(stage):
    # Preserve repository copy and common first-level simplified Chinese
    # for the title's user-editable store name before world reaches the browser.
    common = set(range(32, 127))
    for leading in (*range(0xA1, 0xAA), *range(0xB0, 0xD8)):
        for trailing in range(0xA1, 0xFF):
            text = bytes((leading, trailing)).decode("gb2312", errors="ignore")
            common.update(map(ord, text))
    for folder, pattern in (("scripts", "*.gd"), ("data", "*.json")):
        for source in (stage / folder).rglob(pattern):
            common.update(ord(char) for char in source.read_text(encoding="utf-8-sig") if ord(char) >= 32)
    return common


def stage_core_font(stage):
    original = stage / REGULAR
    shutil.copyfile(original, stage / DEFERRED)
    with TTFont(original, recalcTimestamp=False) as font:
        selected = startup_codepoints(stage)
        covered = set(font.getBestCmap()) & selected
        converter = subset.Subsetter()
        converter.populate(unicodes=selected)
        converter.subset(font)
        if not covered.issubset(font.getBestCmap()):
            raise ValueError("Startup font lost authored or common glyph coverage")
        font.save(original)
