"""Verify the supplied cover sources and their compact central registration."""
import hashlib
import json
import re
from pathlib import Path

CATALOG = "data/art/cover.json"
RUNTIME = "assets/ui/cover.webp"
ICONS = {f"web/icons/favicon-{size}.png": [size, size] for size in (32, 180, 512)}


def need(condition, message):
    if not condition:
        raise ValueError(message)


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def checked_file(root, name):
    need(isinstance(name, str) and name and "\\" not in name and ":" not in name and
         not name.startswith("/") and all(part not in ("", ".", "..") for part in name.split("/")),
         "unsafe cover source path")
    path = (Path(root) / name).resolve()
    need(path.is_relative_to(Path(root).resolve()) and path.is_file(), "missing or escaped cover source: " + name)
    return path


def runtime_font_matches(source, runtime, required_text):
    if digest(source) == digest(runtime):
        return True
    from fontTools.pens.recordingPen import DecomposingRecordingPen
    from fontTools.ttLib import TTFont

    with TTFont(source) as original, TTFont(runtime) as subset:
        source_cmap = original.getBestCmap()
        subset_cmap = subset.getBestCmap()
        required = set(range(32, 127)) | {ord(char) for char in required_text if not char.isspace()}
        if not required <= subset_cmap.keys() <= source_cmap.keys():
            return False
        source_glyphs, subset_glyphs = original.getGlyphSet(), subset.getGlyphSet()
        for cp, name in subset_cmap.items():
            source_glyph = source_glyphs[source_cmap[cp]]
            subset_glyph = subset_glyphs[name]
            original_pen = DecomposingRecordingPen(source_glyphs)
            subset_pen = DecomposingRecordingPen(subset_glyphs)
            source_glyph.draw(original_pen)
            subset_glyph.draw(subset_pen)
            if source_glyph.width != subset_glyph.width or original_pen.value != subset_pen.value:
                return False
    return True


def validate(root, manifest):
    """Return full registered rows after checking the catalog's SHA binding."""
    mounts = [row for row in manifest.get("assets", []) if isinstance(row, dict) and row.get("path") == RUNTIME]
    if "cover_catalog" not in manifest and not mounts:
        return []
    ref = manifest.get("cover_catalog")
    need(isinstance(ref, dict) and set(ref) == {"path", "sha256"} and ref["path"] == CATALOG,
         "invalid cover catalog reference")
    catalog_path = checked_file(root, CATALOG)
    need(digest(catalog_path) == ref["sha256"], "cover catalog checksum mismatch")
    value = json.loads(catalog_path.read_text(encoding="utf-8"))
    need(isinstance(value, dict) and set(value) == {"version", "generation", "composition", "assets"} and
         type(value["version"]) is int and value["version"] in (1,2), "invalid cover catalog")
    generation = value["generation"]
    need(isinstance(generation, dict) and set(generation) == {"a", "b"}, "missing cover generation records")
    for key, row in generation.items():
        need(isinstance(row, dict) and set(row) == {"tool", "version", "prompt_file", "prompt_sha256", "prompt"} and
             row["tool"] == "image_gen.imagegen" and row["version"] == "COVER-v1" and
             row["prompt_file"] == f"tools/cover/prompt_{key}.txt", "invalid cover prompt record")
        source = checked_file(root, row["prompt_file"])
        need(digest(source) == row["prompt_sha256"] and source.read_text(encoding="utf-8") == row["prompt"],
             "cover prompt differs from supplied generation record")
    composition = value["composition"]
    composition_keys = {"script", "script_sha256", "layout", "layout_sha256", "favicon_source", "favicon_source_sha256", "favicon_filter", "favicon_processor"}
    if value["version"] == 2: composition_keys.update(("typography", "typography_sha256", "processor", "processor_sha256"))
    need(isinstance(composition, dict) and set(composition) == composition_keys and
         composition["script"] == "tools/cover/make_title.py" and
         composition["layout"] == "tools/cover/title_layout.json", "invalid cover composition recipe")
    for field in (("script", "layout", "typography", "processor") if value["version"] == 2 else ("script", "layout")):
        need(digest(checked_file(root, composition[field])) == composition[field + "_sha256"],
             "cover composition source changed")
    if value["version"] == 2:
        need(composition["typography"] == "data/ui/cover_typography.json" and composition["processor"] == "tools/cover/staggered_title.py", "unexpected typography source")
        typography = json.loads(checked_file(root, composition["typography"]).read_text(encoding="utf-8"))
        need(isinstance(typography,dict) and all(key in typography for key in ("font","runtime_font","subtitle_font","runtime_subtitle_font")), "invalid typography font mapping")
        title = json.loads(checked_file(root, "data/ui/title.json").read_text(encoding="utf-8"))["copy"]
        for source, runtime, text in (("font", "runtime_font", title["title"]),
                                      ("subtitle_font", "runtime_subtitle_font", typography["subtitle"])):
            need(runtime_font_matches(checked_file(root, typography[source]),
                                      checked_file(root, typography[runtime]), text),
                 "runtime cover font differs from supplied face")
    need(composition["favicon_source"] == ("assets/cover/favicon_master.png" if value["version"] == 2 else "assets/cover/square_1024.png") and
         digest(checked_file(root, composition["favicon_source"])) == composition["favicon_source_sha256"] and
         composition["favicon_filter"] == "Lanczos" and composition["favicon_processor"] == "Pillow 11.3.0",
         "invalid favicon derivation")
    rows = value["assets"]
    need(isinstance(rows, list) and rows, "empty cover asset catalog")
    expected = {path.relative_to(Path(root)).as_posix() for path in (Path(root) / "assets/cover").rglob("*")
                if path.suffix.lower() in (".png", ".webp")}
    expected.update(ICONS)
    expected.add(RUNTIME)
    seen = set()
    for row in rows:
        need(isinstance(row, dict) and set(row) == {"path", "sha256", "dim", "version", "recipe"},
             "invalid cover asset fields")
        name = row["path"]
        need(isinstance(name, str) and name in expected and name not in seen, "unknown or duplicate cover asset")
        seen.add(name)
        checked_file(root, name)
        need(digest(checked_file(root,name)) == row.get("sha256"), "cover asset checksum mismatch: "+name)
        need(isinstance(row["sha256"], str) and re.fullmatch(r"[0-9a-f]{64}", row["sha256"]) and
             type(row["version"]) is int and row["version"] in (1,2) and
             isinstance(row["dim"], list) and len(row["dim"]) == 2 and
             all(type(n) is int and n > 0 for n in row["dim"]) and
             row["recipe"] in ("a", "b", "layout", "favicon", "runtime"), "invalid cover asset provenance")
        if name in ICONS:
            need(row["dim"] == ICONS[name] and row["recipe"] == "favicon", "incorrect favicon dimensions")
    need(seen == expected, "cover asset catalog omits a supplied image")
    by_path = {row["path"]: row for row in rows}
    runtime = by_path[RUNTIME]
    original = by_path["assets/cover/key_art_b_2560x1440.webp"]
    need(runtime["sha256"] == original["sha256"] and runtime["dim"] == original["dim"] and
         runtime["recipe"] == "runtime", "title background differs from supplied B artwork")
    index = {key: runtime[key] for key in ("path", "sha256", "dim", "version")}
    need(mounts == [index], "central title row differs from cover provenance")
    return rows
