"""Select the locally cached Web template by its reviewed SHA-256."""
from hashlib import sha256
import json
from pathlib import Path
import sys
from zipfile import ZIP_STORED, ZipFile, ZipInfo


def select_template(root: Path, use_custom: bool):
    settings = json.loads((root / "scripts/dev/toolchain.json").read_text(encoding="utf-8"))
    directory = root / ".tools/templates"
    official = directory / "web_nothreads_release.zip"
    lock = settings.get("web_size_template", {})
    if use_custom and lock:
        cached = directory / "web_size_release.zip"
        if cached.is_file():
            digest = sha256(cached.read_bytes()).hexdigest()
            if digest == lock["zip_sha256"]:
                return cached.resolve(), {"kind": "custom", "sha256": digest}
            print("Cached Web template SHA-256 differs; using the official template.", file=sys.stderr)
    if not official.is_file():
        raise FileNotFoundError("Run bootstrap.ps1 -WithWebExportTemplates")
    return official.resolve(), {"kind": "official", "sha256": sha256(official.read_bytes()).hexdigest()}


def normalize_template(source: Path, destination: Path):
    """Package the same entries without build timestamps or compression differences."""
    with ZipFile(source) as source_zip, ZipFile(destination, "w") as normalized_zip:
        for name in sorted(source_zip.namelist()):
            entry = ZipInfo(name)
            entry.create_system = 0
            normalized_zip.writestr(entry, source_zip.read(name), compress_type=ZIP_STORED)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("Usage: web_engine_template.py SOURCE_ZIP DESTINATION_ZIP")
    normalize_template(Path(sys.argv[1]), Path(sys.argv[2]))
