"""Build and verify the runtime font subsets from the pinned full source faces."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unicodedata
from zipfile import ZipFile

from fontTools.ttLib import TTFont

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from tools.check_font_coverage import cjk, gd_strings, harvested, json_strings

FONT_DIR = ROOT / "assets/fonts"
TGH_FILE = Path(__file__).with_name("tgh-2013.txt")
SOURCE_REF = "f22f935"
ASCII = set(range(0x20, 0x7F))
CHINESE_PUNCTUATION = set(map(ord, "、。，．·！？…—–：；﹏（）［］〔〕【】《》〈〉“”‘’「」『』﹁﹂﹃﹄～￥％＃＆＋－＝＠　"))
FAMILIES = {
    "LXGWWenKai-Regular.ttf": "Midnight Body",
    "NotoSansSC.ttf": "Midnight Sans",
    "ZhiMangXing-Regular.ttf": "Midnight Brush",
    "LongCang-Regular.ttf": "Midnight Subtitle",
}


def load_json(path):
    return json.loads((ROOT / path).read_text(encoding="utf-8-sig"))


def extract_tgh(archive):
    with ZipFile(archive) as data:
        text = data.read("Unihan_OtherMappings.txt").decode("utf-8")
    rows = [(int(index), int(code, 16)) for code, index in re.findall(
        r"^U\+([0-9A-F]+)\tkTGH\t2013:(\d+)$", text, flags=re.M)]
    rows.sort()
    if [index for index, _ in rows] != list(range(1, 8106)) or len({cp for _, cp in rows}) != 8105:
        raise ValueError("Expected exactly one ideograph for each TGH 2013 index 1–8105")
    return "".join(chr(cp) for _, cp in rows)


def body_strings():
    for folder in ("data", "scripts", "scenes", "themes"):
        for path in sorted((ROOT / folder).rglob("*")):
            if path.suffix not in (".json", ".gd", ".tscn", ".tres"):
                continue
            if path.relative_to(ROOT).parts[:2] in (("scripts", "dev"), ("scenes", "dev")):
                continue
            source = path.read_text(encoding="utf-8-sig")
            yield from (json_strings(json.loads(source)) if path.suffix == ".json" else gd_strings(source))
    yield from load_json("web/copy.json")["copy"].values()


def preflight_ideographs():
    # Preserve the finite CJK preflight for test fixtures and cover source copy.
    for folder in ("tests", "tools/cover"):
        for path in sorted((ROOT / folder).rglob("*")):
            if path.suffix not in (".gd", ".json"):
                continue
            raw = path.read_text(encoding="utf-8-sig")
            values = json_strings(json.loads(raw)) if path.suffix == ".json" else gd_strings(raw)
            for value in values:
                yield from (cp for cp in harvested(value) if cjk(cp))


def printable(points):
    return {
        cp for cp in points
        if unicodedata.category(chr(cp))[0] != "C"
        and unicodedata.category(chr(cp)) not in ("Zl", "Zp")
    }


def corpus():
    return printable(cp for value in body_strings() for cp in harvested(value))


def role_text():
    title = load_json("data/ui/title.json")["copy"]
    cover = load_json("data/ui/cover_typography.json")
    return {
        "ZhiMangXing-Regular.ttf": [
            title["title"], title["credits_title"],
            *(section["title"] for section in title["credits_sections"]),
        ],
        "LongCang-Regular.ttf": [title["subtitle"], cover["subtitle"]],
    }


def character_sets():
    standard = TGH_FILE.read_text(encoding="utf-8").split()
    standard = "".join(standard)
    if len(standard) != 8105 or len(set(standard)) != 8105 or not all(cjk(ord(ch)) for ch in standard):
        raise ValueError("Invalid 8105-character TGH list")
    body = ASCII | CHINESE_PUNCTUATION | set(map(ord, standard)) | corpus() | set(preflight_ideographs())
    return {
        "LXGWWenKai-Regular.ttf": body,
        "NotoSansSC.ttf": body,
        **{name: ASCII | set(map(ord, "".join(values))) for name, values in role_text().items()},
    }


def rename(font, family):
    names = font["name"]
    ps_family = family.replace(" ", "")
    variable = "fvar" in font
    default_style = "Regular"
    legacy_style = "Thin" if variable else default_style
    updates = {
        1: family + (" " + legacy_style if variable else ""),
        3: f"{ps_family}-{legacy_style}-Subset-1",
        4: f"{family} {legacy_style}",
        6: f"{ps_family}-{legacy_style}",
        16: family,
        18: family,
        20: ps_family,
        21: family,
        25: ps_family,
    }
    if variable:
        for instance in font["fvar"].instances:
            if instance.postscriptNameID != 0xFFFF:
                style = names.getDebugName(instance.subfamilyNameID) or default_style
                updates[instance.postscriptNameID] = ps_family + "-" + style.replace(" ", "")
    for record in names.names:
        if record.nameID in updates:
            record.string = updates[record.nameID]
    names.setName(family, 16, 3, 1, 0x409)


def build(sets):
    with tempfile.TemporaryDirectory(prefix="font-subset-", dir=ROOT / ".tools") as temp:
        folder = Path(temp)
        for file, points in sets.items():
            source = folder / file
            source.write_bytes(subprocess.check_output(
                ["git", "show", f"{SOURCE_REF}:assets/fonts/{file}"], cwd=ROOT))
            request = folder / "unicodes.txt"
            request.write_text(",".join(f"U+{cp:04X}" for cp in sorted(points)), encoding="ascii")
            target = folder / "subset.ttf"
            subprocess.run([
                sys.executable, "-B", "-m", "fontTools.subset", str(source),
                f"--unicodes-file={request}", f"--output-file={target}",
                "--no-ignore-missing-unicodes", "--layout-features=*",
                "--name-IDs=*", "--name-languages=*", "--name-legacy",
            ], check=True)
            with TTFont(target, recalcTimestamp=False) as font:
                rename(font, FAMILIES[file])
                font.save(FONT_DIR / file)
            print(f"{file}: {source.stat().st_size} -> {(FONT_DIR / file).stat().st_size} bytes")


def verify(sets):
    for file, points in sets.items():
        path = FONT_DIR / file
        with TTFont(path) as font:
            cmap = font.getBestCmap()
            actual = {cp for cp, glyph in cmap.items() if font.getGlyphID(glyph) != 0}
            family = font["name"].getDebugName(16)
        if actual != points or family != FAMILIES[file]:
            missing = ", ".join(f"U+{cp:04X}" for cp in sorted(points - actual))
            raise ValueError(f"{file}: missing [{missing}], {len(actual - points)} extra; family={family!r}")
        print(f"{file}: {len(actual)} characters, SHA256 {hashlib.sha256(path.read_bytes()).hexdigest()}")


def specimens(directory):
    from PIL import Image, ImageDraw, ImageFont

    directory.mkdir(parents=True, exist_ok=True)
    titles = role_text()
    credits = load_json("data/ui/title.json")["copy"]["credits_sections"]
    web = list(load_json("web/copy.json")["copy"].values())
    body_lines = [line["text"] if isinstance(line, dict) else line for section in credits for line in section["lines"]]
    for file in FAMILIES:
        font = ImageFont.truetype(str(FONT_DIR / file), size=24)
        if file in titles:
            lines = list(dict.fromkeys(titles[file]))
        else:
            chars = "".join(chr(cp) for cp in sorted(corpus() | ASCII))
            lines = [chars[idx:idx + 50] for idx in range(0, len(chars), 50)] + ["", *body_lines, "", *web]
        ascent, descent = font.getmetrics()
        line_height = ascent + descent + 7
        width = 32 + int(max(font.getlength(line) for line in lines)) + 1
        image = Image.new("RGB", (width, 32 + line_height * len(lines)), "#f3e9d6")
        pen = ImageDraw.Draw(image)
        for index, line in enumerate(lines):
            pen.text((16, 16 + index * line_height), line, font=font, fill="#3b2a1e")
        image.save(directory / Path(file).with_suffix(".png"))


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--extract-tgh", type=Path, metavar="UNIHAN_ZIP")
    cli.add_argument("--build", action="store_true")
    cli.add_argument("--specimens", type=Path)
    args = cli.parse_args()
    if args.extract_tgh:
        chars = extract_tgh(args.extract_tgh)
        TGH_FILE.write_text("\n".join(chars[i:i + 100] for i in range(0, len(chars), 100)) + "\n",
                            encoding="utf-8", newline="\n")
        return
    sets = character_sets()
    if args.build:
        (ROOT / ".tools").mkdir(exist_ok=True)
        build(sets)
    verify(sets)
    if args.specimens:
        specimens(args.specimens)


if __name__ == "__main__":
    main()
