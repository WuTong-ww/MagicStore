"""Public cover files and loading-shell parameters, independent of Godot imports."""
import hashlib
import html
import json
import re
import shutil
from pathlib import Path
from art import cover_provenance

ROOT = Path(__file__).resolve().parents[1]
CONFIG = "data/build/cover.json"
IMAGES = {"assets/cover/" + name for name in
          ("loading_1920x1080.webp", "capsule_1200x630.png", "square_1024.png")}


def valid(value):
    if type(value) is not dict or set(value) != {"version", "images", "icons", "public_base", "layout", "copy"}:
        return False
    if type(value["version"]) is not int or value["version"] != 1:
        return False
    for field in ("images", "icons"):
        if type(value[field]) is not list or not all(type(name) is str for name in value[field]):
            return False
    if len(value["images"]) != len(IMAGES) or set(value["images"]) != IMAGES:
        return False
    if len(value["icons"]) != len(cover_provenance.ICONS) or set(value["icons"]) != set(cover_provenance.ICONS):
        return False
    if value["public_base"] != "https://wutong-ww.github.io/MagicStore/":
        return False
    copy = value["copy"]
    if (type(copy) is not dict or set(copy) != {"note_next"} or
            type(copy["note_next"]) is not str or not copy["note_next"].strip()):
        return False
    layout = value["layout"]
    numeric = {"font_px": (16, 32), "progress_height_px": (3, 12), "panel_width_px": (240, 720),
               "edge_px": (12, 48), "bottom_vh": (15, 25), "short_height_px": (480, 720),
               "fullscreen_height_px": (320, 960), "mobile_fullscreen_edge_px": (320, 600),
               "fullscreen_hint_delay_ms": (1000, 10000), "paper_opacity_percent": (50, 95),
               "door_fade_ms": (0, 200), "note_page_delay_ms": (3000, 12000), "note_fade_ms": (0, 1000)}
    colors = {"text_color", "track_color", "fill_color", "background_color"}
    if type(layout) is not dict or set(layout) != set(numeric) | colors | {"object_position"}:
        return False
    if any(type(layout[key]) is not int or not low <= layout[key] <= high for key, (low, high) in numeric.items()):
        return False
    return (layout["object_position"] in ("left center", "left top") and
            all(type(layout[key]) is str and re.fullmatch(r"#[a-fA-F0-9]{6}", layout[key]) for key in colors))


def load_config(root=ROOT):
    value = json.loads((Path(root) / CONFIG).read_text(encoding="utf-8"))
    if not valid(value):
        raise ValueError("Invalid public cover layout")
    return value


def shell_values(shell, variant, root=ROOT):
    config = load_config(root)
    values = {key.upper(): str(value) for key, value in config["layout"].items()}
    values["NOTE_NEXT_LABEL"] = html.escape(config["copy"]["note_next"])
    values["OG_IMAGE"] = config["public_base"] + ("preview/" if variant == "preview" else "") + "capsule_1200x630.png"
    for key, value in values.items():
        shell = shell.replace("$R4_" + key, value)
    if "$R4_" in shell:
        raise ValueError("Unresolved loading cover parameter")
    return shell


def thumbnail_metadata_valid(value):
    if type(value) is not dict or set(value) != {"version", "source_sha256", "thumbnail_sha256"}:
        return False
    if type(value["version"]) is not int or value["version"] != 1:
        return False
    return all(type(value[key]) is str and re.fullmatch(r"[0-9a-f]{64}", value[key])
               for key in ("source_sha256", "thumbnail_sha256"))


def _small_cover(output, root):
    source = Path(output) / "loading_1920x1080.webp"
    thumbnail = root / "web/loading-small.webp"
    metadata = json.loads((root / "web/cover-thumbnail.json").read_text(encoding="utf-8"))
    if not thumbnail_metadata_valid(metadata):
        raise ValueError("Invalid loading thumbnail metadata")
    encoded = thumbnail.read_bytes()
    if len(encoded) > 150_000 or encoded[:4] != b"RIFF" or encoded[8:12] != b"WEBP":
        raise ValueError("Invalid loading thumbnail or exceeds 150 KB")
    if (hashlib.sha256(source.read_bytes()).hexdigest() != metadata["source_sha256"]
            or hashlib.sha256(encoded).hexdigest() != metadata["thumbnail_sha256"]):
        raise ValueError("Loading thumbnail does not match the reviewed cover variant")
    (Path(output) / thumbnail.name).write_bytes(encoded)


def copy_public_files(output, root=ROOT):
    config = load_config(root)
    manifest = json.loads((Path(root) / "assets/ART_ASSET_MANIFEST.json").read_text(encoding="utf-8"))
    records = cover_provenance.validate(root, manifest)
    registered = {row["path"]: row for row in records}
    for name in config["images"] + config["icons"]:
        source = cover_provenance.checked_file(root, name)
        if hashlib.sha256(source.read_bytes()).hexdigest() != registered[name]["sha256"]:
            raise ValueError("Public cover source checksum mismatch: " + name)
        shutil.copy2(source, Path(output) / source.name)
    _small_cover(output, root)
