"""Check cover lettering and capture both real preview exports at the loading page."""
import argparse
from functools import partial
from http.server import ThreadingHTTPServer
import json
from pathlib import Path
from threading import Thread

from playwright.sync_api import sync_playwright

from web_audio_acceptance import QuietHandler


ROOT = Path(__file__).resolve().parents[2]
DESKTOP = ((1280, 529), (1276, 441), (1024, 528), (1920, 1080))
PHONE = (844, 390)
COPY = {
    "github": "进度保存在当前浏览器；预览与正式版的存档分别保存。",
    "modelscope": "进度保存在当前浏览器。",
}


def intersects(first, second):
    return (first[0] < second[2] and second[0] < first[2]
            and first[1] < second[3] and second[1] < first[3])


def open_loading(page, url, deployment):
    page.goto(url, wait_until="domcontentloaded")
    page.wait_for_function("document.querySelector('#loading-cover').naturalWidth === 1920")
    page.wait_for_function("!document.querySelector('#open-door').disabled", timeout=90_000)
    assert page.locator("#storage").inner_text() == COPY[deployment]
    page.evaluate("document.fonts.ready.then(() => true)")


def capture(page, report, name, picture):
    page.screenshot(path=report / f"{name}.png", scale="css")
    geometry = page.evaluate("""() => {
        const cover = document.querySelector('#loading-cover');
        const paper = document.querySelector('#paper');
        const door = document.querySelector('#open-door');
        const style = getComputedStyle(cover);
        const box = node => {
            const rect = node.getBoundingClientRect();
            return [rect.left, rect.top, rect.right, rect.bottom];
        };
        return {viewport: [innerWidth, innerHeight], image: [cover.naturalWidth, cover.naturalHeight],
            fit: style.objectFit, position: style.objectPosition, cover: box(cover), paper: box(paper),
            door: box(door), heights: [paper.clientHeight, paper.scrollHeight]};
    }""")
    width, height = page.viewport_size["width"], page.viewport_size["height"]
    assert geometry["viewport"] == [width, height], geometry
    assert geometry["image"] == picture["size"] and geometry["fit"] == "cover", geometry
    left, top, right, bottom = geometry["cover"]
    scale = max((right - left) / picture["size"][0], (bottom - top) / picture["size"][1])
    x_position, y_position = (float(value.rstrip("%")) / 100 for value in geometry["position"].split())
    x = left + x_position * (right - left - picture["size"][0] * scale)
    y = top + y_position * (bottom - top - picture["size"][1] * scale)
    sx, sy, sw, sh = picture["safe_rect"]
    # This source-art rectangle encloses both title lines and the subtitle.
    lettering = (x + sx * scale, y + sy * scale, x + (sx + sw) * scale, y + (sy + sh) * scale)
    assert 0 <= lettering[0] < lettering[2] <= width and 0 <= lettering[1] < lettering[3] <= height, lettering
    assert not intersects(lettering, geometry["paper"]), (lettering, geometry["paper"])
    px, py, pr, pb = geometry["paper"]
    dx, dy, dr, db = geometry["door"]
    assert 0 <= px <= dx < dr <= pr <= width and 0 <= py <= dy < db <= pb <= height, geometry
    assert geometry["heights"][1] <= geometry["heights"][0] + 1, geometry


def check_site(browser, site, deployment, report, picture):
    metadata = json.loads((site / "build-info.json").read_text(encoding="utf-8"))
    assert metadata["variant"] == "preview" and metadata["deployment"] == deployment, metadata
    server = ThreadingHTTPServer(("127.0.0.1", 0), partial(QuietHandler, directory=site))
    Thread(target=server.serve_forever, daemon=True).start()
    url = f"http://127.0.0.1:{server.server_port}/index.html"
    failures = 0

    def check(page, width, height, tag=""):
        nonlocal failures
        name = f"{deployment}-{width}x{height}{tag}"
        try:
            capture(page, report, name, picture)
            print(f"PASS {name}", flush=True)
        except AssertionError as error:
            failures += 1
            print(f"FAIL {name} {error}", flush=True)

    try:
        desktop = browser.new_page(viewport={"width": DESKTOP[0][0], "height": DESKTOP[0][1]})
        open_loading(desktop, url, deployment)
        for width, height in DESKTOP:
            desktop.set_viewport_size({"width": width, "height": height})
            check(desktop, width, height)
        desktop.close()
        phone = browser.new_page(viewport={"width": PHONE[0], "height": PHONE[1]},
                                 is_mobile=True, has_touch=True, device_scale_factor=2)
        open_loading(phone, url, deployment)
        check(phone, *PHONE, tag="-phone")
        phone.close()
    finally:
        server.shutdown()
        server.server_close()
    return failures


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("github", type=Path)
    parser.add_argument("modelscope", type=Path)
    parser.add_argument("report", type=Path)
    args = parser.parse_args()
    args.report.mkdir(parents=True, exist_ok=False)
    style = json.loads((ROOT / "data/ui/cover_typography.json").read_text(encoding="utf-8"))
    picture = style["outputs"]["loading_1920x1080"]
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(channel="chrome", args=["--enable-unsafe-swiftshader"])
        failures = sum(check_site(browser, site.resolve(), deployment, args.report, picture)
                       for deployment, site in (("github", args.github), ("modelscope", args.modelscope)))
        browser.close()
    print(f"LOADING LAYOUT: {2 * (len(DESKTOP) + 1)} viewports, {failures} failures", flush=True)
    return bool(failures)


if __name__ == "__main__":
    raise SystemExit(main())
