"""Deterministic two-line typography, called only by make_title.py."""
from __future__ import annotations
import hashlib
import json
import math
import shutil
from pathlib import Path
import PIL
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont, ImageOps

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "assets/cover"
STYLE = ROOT / "data/ui/cover_typography.json"
LANCZOS = Image.Resampling.LANCZOS


def validate_typography(c):
    def numbers(v, count):
        return isinstance(v, list) and len(v) == count and all(type(n) in (int, float) and math.isfinite(n) for n in v)
    assert type(c) is dict and type(c.get("version")) is int and c["version"] == 1
    assert c["lines"] == ["零点", "杂货铺"] and c["subtitle"].strip()
    assert c["palette"] in c["palettes"] and set(c["palettes"]) == {"A", "B", "C"}
    for colors in c["palettes"].values():
        assert len(colors) == 2
        for color in colors: ImageColor(color)
    for key in ("outline_color", "shadow_color"): ImageColor(c[key])
    for key in ("font", "runtime_font", "subtitle_font", "runtime_subtitle_font"):
        p = (ROOT / c[key]).resolve()
        assert p.is_relative_to(ROOT) and c[key].startswith("assets/") and p.suffix == ".ttf"
        if not key.startswith("runtime_"): assert p.is_file()
    assert 0 < c["outline_px"] <= 16 and 0 < c["shadow_blur"] <= 30 and 0 <= c["shadow_opacity"] <= 1
    assert numbers(c["shadow_offset"], 2)
    assert all(numbers(row, 2) and row[0] >= 0 and 0 < row[1] <= 1 for row in c["shadow_layers"])
    r = c["reference"]
    assert numbers(r["font_sizes"], 2) and 0 < r["font_sizes"][1] < r["font_sizes"][0]
    for key in ("second_xy", "subtitle_xy"): assert numbers(r[key], 2)
    for key in ("subtitle_size", "subtitle_outline", "padding"): assert r[key] > 0
    seal = c["seal"]
    assert seal["text"] == "零点" and (ROOT / seal["font"]).is_file()
    assert 0 < seal["size"] < r["font_sizes"][1] and 0 < seal["overlap"] < 1 and abs(seal["angle"]) <= 3
    ImageColor(seal["color"]); ImageColor(seal["paper"])
    for name, spec in c["outputs"].items():
        assert name in ("loading_1920x1080", "capsule_1200x630", "capsule_630x500", "square_1024")
        assert numbers(spec["size"], 2) and min(spec["size"]) >= 300
        assert numbers(spec["crop"], 4) and 0 <= spec["crop"][0] < spec["crop"][2] <= 1 and 0 <= spec["crop"][1] < spec["crop"][3] <= 1
        assert numbers(spec["safe_rect"], 4)
        x, y, w, h = spec["safe_rect"]
        assert min(x, y) >= 0 and min(w, h) > 0 and x+w <= spec["size"][0] and y+h <= spec["size"][1]
    g = c["game"]
    assert numbers(g["font_sizes"], 2) and 0 < g["font_sizes"][1] < g["font_sizes"][0]
    for rect in g["rects"]+[g["subtitle_rect"], g["seal_rect"]]:
        assert numbers(rect, 4) and min(rect[:2]) >= 0 and min(rect[2:]) > 0 and rect[0]+rect[2] <= 1920 and rect[1]+rect[3] <= 1080
    assert c["favicon"]["character"] == "零" and 0 < c["favicon"]["padding"] < c["favicon"]["size"]/2


def ImageColor(color):
    from PIL.ImageColor import getrgb
    assert isinstance(color, str) and len(color) == 7 and color.startswith("#")
    return getrgb(color)


def mask(text, font_path, pixels):
    font = ImageFont.truetype(str(ROOT / font_path), round(pixels))
    box = font.getbbox(text)
    im = Image.new("L", (box[2]-box[0], box[3]-box[1]))
    ImageDraw.Draw(im).text((-box[0], -box[1]), text, font=font, fill=255)
    return im.crop(im.getbbox())


def colored(alpha, color):
    im = Image.new("RGBA", alpha.size, ImageColor(color)+(0,))
    im.putalpha(alpha)
    return im


def lettering(c, make_seal, legacy, caption=True, tight=False):
    r = c["reference"]
    pad = r["padding"]
    masks = [mask(text, c["font"], px) for text, px in zip(c["lines"], r["font_sizes"])]
    second = list(r["second_xy"])
    if tight: second = [second[0]*0.65, second[1]*0.9]
    positions = [(pad, pad), (pad+round(second[0]), pad+round(second[1]))]
    width = max(x+m.width for (x,y),m in zip(positions,masks))+pad*2
    sub = mask(c["subtitle"],c["subtitle_font"],r["subtitle_size"]) if caption else None
    if sub is not None: width = max(width,positions[1][0]+sub.width+pad*2)
    height = round(r["subtitle_xy"][1]+r["subtitle_size"]+pad*3)
    layers = []
    for m, xy in zip(masks, positions):
        full = Image.new("L", (width, height)); full.paste(m, xy); layers.append(full)
    shape = ImageChops.lighter(*layers)
    shade = shape.filter(ImageFilter.GaussianBlur(c["shadow_blur"]))
    shade = shade.point(lambda a: round(a*c["shadow_opacity"]))
    result = Image.new("RGBA", shape.size)
    result.alpha_composite(colored(shade,c["shadow_color"]), tuple(c["shadow_offset"]))
    for alpha, color in zip(layers,c["palettes"][c["palette"]]):
        border = alpha.filter(ImageFilter.MaxFilter(c["outline_px"]*2+1))
        result.alpha_composite(colored(border,c["outline_color"]))
        result.alpha_composite(colored(alpha,color))
    seal_config = dict(legacy)
    seal_config["em"] = c["seal"]["size"]
    seal_config["seal"] = {**legacy["seal"], **c["seal"], "size_em":1}
    seal = make_seal(seal_config)
    x, y = positions[1]
    result.alpha_composite(seal, (round(x+masks[1].width-seal.width*c["seal"]["overlap"]), round(y+masks[1].height-seal.height*c["seal"]["overlap"])))
    if caption:
        sub_full = Image.new("L",shape.size)
        sub_full.paste(sub,(positions[1][0],pad+r["subtitle_xy"][1]))
        result.alpha_composite(colored(sub_full.filter(ImageFilter.MaxFilter(r["subtitle_outline"]*2+1)),c["outline_color"]))
        result.alpha_composite(colored(sub_full,c["palettes"]["A"][0]))
    bounds = result.getbbox()
    return result.crop((max(0,bounds[0]-legacy["padding"]),max(0,bounds[1]-legacy["padding"]),min(width,bounds[2]+legacy["padding"]),min(height,bounds[3]+legacy["padding"])))


def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()


def register():
    catalog_path = ROOT / "data/art/cover.json"
    catalog = json.loads(catalog_path.read_text("utf-8"))
    previous = {r["path"]:r for r in catalog["assets"]}
    catalog["version"] = 2
    composition = catalog["composition"]
    for field, name in (("script","tools/cover/make_title.py"),("layout","tools/cover/title_layout.json"),("typography","data/ui/cover_typography.json"),("processor","tools/cover/staggered_title.py")):
        composition[field] = name; composition[field+"_sha256"] = sha(ROOT/name)
    composition.update(favicon_source="assets/cover/favicon_master.png",favicon_source_sha256=sha(OUT/"favicon_master.png"),favicon_filter="Lanczos",favicon_processor="Pillow "+PIL.__version__)
    files = sorted(p for p in OUT.rglob("*") if p.suffix.lower() in (".png",".webp"))
    files += [ROOT/f"web/icons/favicon-{s}.png" for s in (32,180,512)] + [ROOT/"assets/ui/cover.webp"]
    rows = []
    for p in files:
        name = p.relative_to(ROOT).as_posix(); digest = sha(p)
        with Image.open(p) as im: dimensions = list(im.size)
        recipe = "runtime" if name == "assets/ui/cover.webp" else "favicon" if name.startswith("web/icons/") else "a" if p.name.startswith("key_art_a_") else "b" if p.name.startswith("key_art_b_") else "layout"
        old = previous.get(name)
        version = old["version"] if old and old["sha256"] == digest else 1 if "/compare/legacy/" in name else 2
        rows.append(dict(path=name,sha256=digest,dim=dimensions,version=version,recipe=recipe))
    catalog["assets"] = rows
    catalog_path.write_bytes((json.dumps(catalog,ensure_ascii=False,indent=2)+"\n").encode("utf-8"))
    manifest_path = ROOT/"assets/ART_ASSET_MANIFEST.json"
    manifest = json.loads(manifest_path.read_text("utf-8"))
    manifest["cover_catalog"]["sha256"] = sha(catalog_path)
    manifest_path.write_bytes((json.dumps(manifest,ensure_ascii=False,separators=(",",":"))+"\n").encode("utf-8"))


def build_staggered(legacy, save_pair, make_seal, crop_background):
    c = json.loads(STYLE.read_text("utf-8")); validate_typography(c)
    archive = OUT/"compare/legacy"
    assert archive.resolve().is_relative_to(OUT.resolve())
    archive.mkdir(parents=True,exist_ok=True)
    for name in list(c["outputs"])+["title_zhimangxing"]:
        for suffix in (".png",".webp"):
            source=OUT/(name+suffix); target=archive/source.name
            if not target.exists(): shutil.copy2(source,target)
    shutil.copy2(ROOT/c["subtitle_font"],ROOT/c["runtime_subtitle_font"])
    raw = lettering(c,make_seal,legacy,False)
    save_pair(raw.resize((legacy["output_width"],round(raw.height*legacy["output_width"]/raw.width)),LANCZOS),OUT/"title_zhimangxing.png",legacy)
    art = Image.open(OUT/"key_art_a_2560x1440.png").convert("RGB")
    report = []
    board = Image.new("RGB",(1320,660),c["outline_color"])
    for index,(name,spec) in enumerate(c["outputs"].items()):
        brand = lettering(c,make_seal,legacy,True,spec.get("tight",False))
        x,y,w,h=spec["safe_rect"]
        brand=ImageOps.contain(brand,(w,h),LANCZOS)
        im=crop_background(art,spec)
        im.alpha_composite(brand,(x,y))
        im=im.convert("RGB"); save_pair(im,OUT/(name+".png"),legacy)
        thumb=im.resize((300,round(im.height*300/im.width)),LANCZOS)
        save_pair(thumb,OUT/"review"/(name+"_300w.png"),legacy)
        board.paste(thumb,(index*330+12,22))
        with Image.open(archive/(name+".png")) as before:
            before.thumbnail((300,300),LANCZOS); board.paste(before,(index*330+12,350))
        report.append(f"- {name}: title block {brand.width}×{brand.height} at ({x}, {y}); right {x+brand.width} <= safe {x+w}.")
    save_pair(board,OUT/"review/thumbnails_300w.png",legacy)
    icon = Image.new("RGB",(c["favicon"]["size"],)*2,c["outline_color"])
    alpha = mask(c["favicon"]["character"],c["font"],c["favicon"]["font_size"])
    extent=c["favicon"]["size"]-c["favicon"]["padding"]*2
    alpha=ImageOps.contain(alpha,(extent,extent),LANCZOS)
    icon.paste(ImageColor(c["palettes"]["A"][0]),((icon.width-alpha.width)//2,(icon.height-alpha.height)//2),alpha)
    save_pair(icon,OUT/"favicon_master.png",legacy)
    for side in (32,180,512): icon.resize((side,side),LANCZOS).save(ROOT/f"web/icons/favicon-{side}.png",optimize=True)
    (OUT/"review/staggered_layout.md").write_bytes(("# 两行标题输出边界\n\n方案 C；上排为新版，下排为保留的旧版。\n\n"+"\n".join(report)+"\n").encode("utf-8"))
    register()
