"""Public cover files and loading-shell parameters, independent of Godot imports."""
import hashlib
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
    if type(value) is not dict or set(value) != {"version", "images", "icons", "public_base", "layout"}:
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
    layout = value["layout"]
    numeric = {"font_px": (16, 32), "progress_height_px": (3, 12), "panel_width_px": (240, 720),
               "edge_px": (12, 48), "bottom_vh": (15, 25), "short_height_px": (480, 720), "paper_opacity_percent": (50, 95)}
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
    values["OG_IMAGE"] = config["public_base"] + ("preview/" if variant == "preview" else "") + "capsule_1200x630.png"
    for key, value in values.items():
        shell = shell.replace("$R4_" + key, value)
    if "$R4_" in shell:
        raise ValueError("Unresolved loading cover parameter")
    return shell


def _small_cover(output):
    from PIL import Image

    source = Path(output) / "loading_1920x1080.webp"
    target = Path(output) / "loading-small.webp"
    with Image.open(source) as original:
        image = original.convert("RGB")
        image.thumbnail((960, 540), Image.Resampling.LANCZOS)
        image.save(target, "WEBP", quality=80, method=6)
    if target.stat().st_size > 150_000:
        raise ValueError("Initial cover exceeds 150 KB")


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
    _small_cover(output)
