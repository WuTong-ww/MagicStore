"""Capture representative exported Game texture pairs in Chrome."""
import argparse
from base64 import b64encode
from html import escape
import json
from pathlib import Path
import struct

from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright

from pck_audit import directory


SAMPLES = {
    "场景": [
        "assets/generated_scenes/runtime/v3_final/S02/day/v3r3/C.png",
        "assets/generated_scenes/runtime/v3_final/S03/night/v3r3_subset/B_all.png",
        "assets/generated_scenes/runtime/v3_final/S07/day/v3r3_selected/B_all.png",
    ],
    "人物部件": [
        "assets/portraits/v3/v3r1/parts/hair_front/hair_front_01.png",
        "assets/portraits/v3/v3r1/parts/outfit/outfit_01.png",
        "assets/portraits/r4/scarf-front.png",
    ],
    "封面及标题": [
        "assets/ui/cover.webp",
        "assets/ui/title_wood_sign.png",
        "assets/generated_scenes/runtime/title/S01_hanging_sign.png",
    ],
    "界面贴图": [
        "assets/ui/material_v3/paper_tag.png",
        "assets/ui/material_v3/notebook.png",
        "assets/ui/material_v3/wax_seal.png",
    ],
}


def export_images(pack):
    rows = {row["source"]: row for row in directory(pack)["files"] if row["path"].endswith(".ctex")}
    payloads = {}
    with pack.open("rb") as stream:
        for category in SAMPLES.values():
            for path in category:
                row = rows[path]
                stream.seek(row["offset"])
                header = stream.read(56)
                if header[:4] != b"GST2" or struct.unpack_from("<I", header, 36)[0] != 2:
                    raise ValueError(f"Expected a Godot WebP texture: {path}")
                length = struct.unpack_from("<I", header, 52)[0]
                if length + len(header) > row["bytes"]:
                    raise ValueError(f"Texture payload exceeds pack entry: {path}")
                payloads[path] = (stream.read(length), row["bytes"])
    return payloads


def is_lossy_webp(data):
    if data[:4] != b"RIFF" or data[8:12] != b"WEBP":
        raise ValueError("Invalid WebP header")
    offset = 12
    while offset + 8 <= len(data):
        kind, size = struct.unpack_from("<4sI", data, offset)
        if kind in (b"VP8 ", b"VP8L"):
            return kind == b"VP8 "
        offset += 8 + size + size % 2
    raise ValueError("Missing WebP image payload")


def compare(before, after, output):
    from io import BytesIO

    reports = {}
    sections = []
    for category, paths in SAMPLES.items():
        sections.append(f"<h2>{escape(category)}</h2>")
        for path in paths:
            previous, before_size = before[path]
            current, after_size = after[path]
            with Image.open(BytesIO(previous)) as left, Image.open(BytesIO(current)) as right:
                a, b = left.convert("RGBA"), right.convert("RGBA")
            if a.size != b.size:
                raise ValueError(f"Image dimensions changed: {path}")
            if category == "场景" and max(b.size) > 2048:
                raise ValueError(f"Scene exceeds 2048 pixels: {path}")
            alpha = ImageChops.difference(a.getchannel("A"), b.getchannel("A"))
            reports[path] = {"category": category, "dimensions": a.size, "before": before_size,
                             "after": after_size, "alpha_max_difference": alpha.getextrema()[1],
                             "lossy_after": is_lossy_webp(current)}
            images = "".join(f'<img alt="" src="data:image/webp;base64,{b64encode(pixels).decode()}">'
                             for pixels in (previous, current))
            sections.append(f"<h3>{escape(path)}</h3><div class='row'>{images}</div>")
    (output / "samples.json").write_text(json.dumps(reports, ensure_ascii=False, indent=2), encoding="utf-8")
    missing = [path for path, report in reports.items() if not report["lossy_after"]]
    if missing:
        raise ValueError("Samples still use lossless WebP: " + ", ".join(missing))
    return "\n".join(sections)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--chrome", default=r"C:\Program Files\Google\Chrome\Application\chrome.exe")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=False)
    pairs = compare(export_images(args.before), export_images(args.after), args.output)
    content = """<!doctype html><meta charset="utf-8"><style>
    body {background:#211d1a;color:#f6e0ba;font:16px sans-serif;margin:24px}
    h2 {margin-top:38px} h3 {overflow-wrap:anywhere;font:14px monospace}
    .row,.head {display:grid;grid-template-columns:1fr 1fr;gap:12px}
    img {width:100%;height:280px;object-fit:contain;background:linear-gradient(90deg,#fbefdc 50%,#392b22 50%)}
    </style><h1>贴图导入对比</h1><div class="head"><strong>改前</strong><strong>改后</strong></div>"""
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(executable_path=args.chrome)
        page = browser.new_page(viewport={"width": 1280, "height": 720})
        page.set_content(content + pairs, wait_until="load")
        page.evaluate("Promise.all(Array.from(document.images, image => image.decode()))")
        page.screenshot(path=args.output / "texture-comparison.png", full_page=True)
        for index, heading in enumerate(page.locator("h2").all(), 1):
            group = heading.evaluate_handle("""heading => {
                const section = document.createElement('section');
                heading.before(section);
                let row = heading;
                while (row && (row === heading || row.tagName !== 'H2')) {
                    const next = row.nextElementSibling;
                    section.appendChild(row);
                    row = next;
                }
                return section;
            }""").as_element()
            group.screenshot(path=args.output / f"texture-class-{index}.png")
        browser.close()


if __name__ == "__main__":
    main()
