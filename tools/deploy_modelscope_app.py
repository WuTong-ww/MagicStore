"""Assemble a local ModelScope Docker Studio bundle from a Godot web export."""
from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path, PurePosixPath

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from server.ai import gateway, web_followup, web_gameplay, web_policy
from server.web_app import PRECOMPRESSED_ASSET_TYPES, public_asset

TEMPLATES = ROOT / "deploy/modelscope_app"
RUNTIME_FILES = (
    "server/web_app.py",
    "server/ai/gateway.py",
    "server/ai/web_policy.py",
    "server/ai/web_gameplay.py",
    "server/ai/web_followup.py",
    "server/ai/api_endpoint.py",
    "server/ai/model_request_policy.py",
    "server/ai/person_generation.py",
    "data/ai/web_gateway.json",
    "data/ai/case_transport.json",
    "data/ai/web_dialogue_modes.json",
    "data/ai/fixed_followup_topics.json",
    web_followup.FAST_PATH,
    web_followup.MODEL_PATH,
    "data/content.json",
    "data/divination.json",
    "data/people/character_protocol.json",
    "data/people/family_dialogue_policy.json",
    "data/shop/catalog.json",
)


def studio_config_valid(value):
    return (isinstance(value, dict)
            and set(value) == {"$schema", "sdk_type", "resource_configuration", "port"}
            and value["$schema"] == "https://modelscope.cn/api/v1/studios/deploy_schema.json"
            and value["sdk_type"] == "docker" and type(value["port"]) is int and value["port"] == 7860
            and value["resource_configuration"] == "platform/2v-cpu-16g-mem")


def assemble(web_root, output):
    web_root, output = web_root.resolve(), output.resolve()
    if not web_root.is_dir() or not (web_root / "index.html").is_file():
        raise ValueError("web build has no index.html")
    if output.exists() or output.is_relative_to(web_root):
        raise ValueError("output must be a new directory outside the web build")
    metadata = json.loads((TEMPLATES / "ms_deploy.json").read_text(encoding="utf-8"))
    if not studio_config_valid(metadata):
        raise ValueError("invalid ModelScope deploy template")
    settings = json.loads((ROOT / "data/ai/web_gateway.json").read_text(encoding="utf-8"))
    if not web_policy.settings_valid(settings):
        raise ValueError("invalid web gateway settings")
    gateway.load_topics()
    gateway.family_guard()
    _, registered, _ = web_gameplay.load_catalogs()
    followups, _, public_lines = web_followup.load_catalogs(registered)
    if public_lines != web_followup.compile_public_lines(ROOT, followups):
        raise ValueError("stale public follow-up lines")
    registry_path = gateway.load_family_settings()["registry_path"].removeprefix("res://")
    registry = json.loads((ROOT / registry_path).read_text(encoding="utf-8"))
    family_files = tuple(path.removeprefix("res://") for path in registry["template_paths"])

    def copy_file(source, target):
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, target)

    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".modelscope-", dir=output.parent) as tmp:
        staged = Path(tmp) / "bundle"
        site = staged / "site"
        compressible = []
        for asset in web_root.rglob("*"):
            relative = asset.relative_to(web_root)
            if not public_asset(PurePosixPath(*relative.parts)) or not asset.is_file():
                continue
            if asset.is_symlink() or asset.resolve() != asset:
                raise ValueError("web build asset uses a link: " + relative.as_posix())
            copy_file(asset, site / relative)
            if relative.suffix.lower() in PRECOMPRESSED_ASSET_TYPES:
                compressible.append(relative.as_posix())
        if not (site / "index.html").is_file():
            raise ValueError("web build has no regular index.html")
        if compressible:
            node = shutil.which("node")
            if node is None:
                raise ValueError("Node.js is required to precompress ModelScope assets")
            result = subprocess.run(
                [node, str(ROOT / "tools/modelscope_precompress.cjs")],
                input=json.dumps(sorted(compressible)), text=True, encoding="utf-8",
                cwd=site, capture_output=True,
            )
            if result.returncode:
                raise ValueError("ModelScope asset precompression failed: " + result.stderr.strip())
        for relative in (*RUNTIME_FILES, registry_path, *family_files):
            copy_file(ROOT / relative, staged / relative)
        (staged / web_followup.PUBLIC_LINES_PATH).write_text(
            json.dumps(public_lines, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        for name in ("Dockerfile", "README.md", "ms_deploy.json", "requirements.txt"):
            copy_file(TEMPLATES / name, staged / name)
        if output.exists():
            raise ValueError("output directory already exists")
        staged.rename(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--web-build", type=Path, required=True, help="directory containing the web export index.html")
    parser.add_argument("--output", type=Path, required=True, help="new local Studio deployment directory")
    options = parser.parse_args()
    try:
        assemble(options.web_build, options.output)
    except (OSError, ValueError) as error:
        parser.exit(1, str(error) + "\n")
    print(options.output.resolve())


if __name__ == "__main__":
    main()
