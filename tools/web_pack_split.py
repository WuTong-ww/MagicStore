"""Partition a Godot 4.6.3 public PCK without changing any resource paths."""
from hashlib import md5, sha256
import json
from pathlib import Path
import re
import struct

from pck_audit import directory


HEADER = struct.Struct("<6IQQ64x")
ENTRY = struct.Struct("<QQ16sI")
PACK_ORDER = ("core", "world", "oracle", "music")
WORLD_SCENE = re.compile(r"^(?:scenes/shop/|assets/generated_scenes/(?:runtime/)?(?:v3_final/S0[14567]/|v2/))")


def _json(root, path):
    return json.loads((root / path).read_text(encoding="utf-8"))


def _first_case(root):
    story = _json(root, "data/story/rules.json")
    case_id = story["case_order"][0]
    entries = _json(root, "data/cases/index.json")["definitions"]
    case_path = next(row["path"].removeprefix("res://") for row in entries if row["id"] == case_id)
    return _json(root, case_path)


def _core_sources(root):
    first_case = _first_case(root)
    deck = _json(root, "data/oracle/card_art.json")["tarot"]
    npc_id = first_case["outcomes"]["subject_id"]
    people = _json(root, "data/people/appearance_parts.json")
    npc = _json(root, "data/story/npcs.json")["npcs"][npc_id]
    paths = {deck[card["deck_id"]] for card in first_case["cards"] if card["deck_id"] in deck}
    for preset in (npc_id, "portrait_lin"):
        paths.update(people["presets"].get(preset, {}).get("paths", {}).values())
    for layer, part_id in npc["appearance"]["parts"].items():
        part = next(row for row in people["parts"][layer] if row["id"] == part_id)
        paths.add(part.get("path", ""))
        paths.update(part.get("paths", {}).values())
    return {path.removeprefix("res://") for path in paths if path}


def _owner_rows(stream, rows):
    owners = {}
    for row in rows:
        if row["path"].startswith("scenes/shop/") and row["path"].endswith(".remap"):
            stream.seek(row["offset"])
            text = stream.read(row["bytes"]).decode("utf-8")
            match = re.search(r'^path="res://([^"]+)"$', text, re.MULTILINE)
            if not match:
                raise ValueError("Invalid exported scene remap: " + row["path"])
            owners[match.group(1)] = row["path"].removesuffix(".remap")
    return owners


def _group_for(source, core):
    source = source.removesuffix(".import")
    if source in core:
        return "core"
    if source.startswith("assets/oracle/rws/"):
        return "oracle"
    if source.startswith("assets/audio/music/"):
        return "music"
    if WORLD_SCENE.match(source) or source.startswith(("assets/portraits/", "assets/items/", "assets/past_lives/")):
        return "world"
    return "core"


def _align(stream, width):
    stream.write(bytes(-stream.tell() % width))


def _emit_pack(source, rows, path):
    with path.open("xb+") as output:
        output.write(bytes(HEADER.size))
        _align(output, 16)
        file_base = output.tell()
        entries = []
        for row in rows:
            source.seek(row["offset"])
            data = source.read(row["bytes"])
            if len(data) != row["bytes"]:
                raise ValueError("Truncated input resource: " + row["path"])
            entries.append((row["path"], output.tell() - file_base, len(data), md5(data, usedforsecurity=False).digest()))
            output.write(data)
            _align(output, 16)
        directory_offset = output.tell()
        output.write(struct.pack("<I", len(entries)))
        for name, offset, length, digest in entries:
            name = name.encode("utf-8")
            name += bytes(-len(name) % 4)
            output.write(struct.pack("<I", len(name)))
            output.write(name)
            output.write(ENTRY.pack(offset, length, digest, 0))
        output.seek(0)
        output.write(HEADER.pack(0x43504447, 3, 4, 6, 3, 2, file_base, directory_offset))


def split_public_pack(source, output, root):
    source, output = Path(source), Path(output)
    core = _core_sources(root)
    rows = directory(source)["files"]
    assignments = {key: [] for key in PACK_ORDER}
    manifest = {}
    with source.open("rb") as stream:
        owners = _owner_rows(stream, rows)
        for row in rows:
            group = _group_for(owners.get(row["path"], row["source"]), core)
            assignments[group].append(row)
        for group, resources in assignments.items():
            if not resources:
                if group == "music":
                    continue
                raise ValueError("Missing export resources for pack: " + group)
            temporary = output / (group + ".pck")
            _emit_pack(stream, resources, temporary)
            exported = directory(temporary)["files"]
            actual = {(row["path"], row["bytes"]) for row in exported}
            if actual != {(row["path"], row["bytes"]) for row in resources}:
                raise ValueError("Split pack index differs: " + group)
            with temporary.open("rb") as packed:
                for original, duplicate in zip(resources, exported, strict=True):
                    stream.seek(original["offset"])
                    packed.seek(duplicate["offset"])
                    if packed.read(duplicate["bytes"]) != stream.read(original["bytes"]):
                        raise ValueError("Split pack payload differs: " + original["path"])
                packed.seek(0)
                digest = sha256(packed.read()).hexdigest()
            name = f"{group}-{digest[:20]}.pck"
            temporary.rename(output / name)
            manifest[group] = {"file": name, "sha256": digest, "bytes": (output / name).stat().st_size}
    return manifest
