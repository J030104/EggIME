#!/usr/bin/env python3
"""Acquire the public base model independently of every installed input method."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
from importlib import metadata
import json
import os
from pathlib import Path
import shutil
import sys
from urllib.request import urlopen

os.environ["HF_HUB_DISABLE_IMPLICIT_TOKEN"] = "1"
os.environ["HF_HUB_DISABLE_XET"] = "1"
from huggingface_hub import hf_hub_download, snapshot_download

MODEL_ID = "mlx-community/Qwen2.5-0.5B-4bit"
MODEL_REVISION = "8b4323d7cf06a376179d6eb5358ed1c66902529a"
LICENSE_REVISION = "060db6499f32faf8b98477b0a26969ef7d8b9987"
PYTHON_SOURCE_REVISION = "7f93a7d443d97f08e3afc6e24a3c675e9994b6aa"
PYTHON_NOTICES = [
    "LICENSE", "LICENSE.bdb.txt", "LICENSE.bzip2.txt", "LICENSE.cpython.txt",
    "LICENSE.expat.txt", "LICENSE.libX11.txt", "LICENSE.libXau.txt",
    "LICENSE.libedit.txt", "LICENSE.libffi.txt", "LICENSE.liblzma.txt",
    "LICENSE.libuuid.txt", "LICENSE.libxcb.txt", "LICENSE.mpdecimal.txt",
    "LICENSE.ncurses.txt", "LICENSE.openssl-1.1.txt", "LICENSE.openssl-3.txt",
    "LICENSE.sqlite.txt", "LICENSE.tcl.txt", "LICENSE.tix.txt", "LICENSE.zlib.txt",
    "python-licenses.rst",
]


def download_python_notice(name: str, directory: Path) -> dict:
    source = (
        "https://raw.githubusercontent.com/astral-sh/python-build-standalone/"
        + PYTHON_SOURCE_REVISION + "/" + name
    )
    with urlopen(source, timeout=30) as response:
        data = response.read()
    (directory / name).write_bytes(data)
    return {"path": name, "source": source, "sha256": hashlib.sha256(data).hexdigest()}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--resources", type=Path, required=True)
    parser.add_argument("--licenses", type=Path, required=True)
    args = parser.parse_args()
    args.resources.mkdir(parents=True, exist_ok=True)
    args.licenses.mkdir(parents=True, exist_ok=True)
    snapshot_download(
        MODEL_ID, revision=MODEL_REVISION, token=False,
        local_dir=args.resources / "model",
        allow_patterns=["*.json", "*.safetensors", "*.txt", "*.md"],
    )
    base_revision = LICENSE_REVISION
    license_file = hf_hub_download(
        "Qwen/Qwen2.5-0.5B", "LICENSE", revision=base_revision, token=False
    )
    shutil.copyfile(license_file, args.licenses / "Qwen2.5-Apache-2.0.txt")
    python_notices = args.licenses / "Python-standalone"
    python_notices.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(max_workers=8) as pool:
        standalone_notices = list(pool.map(
            lambda name: download_python_notice(name, python_notices), PYTHON_NOTICES
        ))
    shutil.rmtree(args.licenses / "dependencies", ignore_errors=True)
    dependencies = []
    for distribution in metadata.distributions():
        name = distribution.metadata.get("Name", "unknown")
        dependencies.append({
            "name": name, "version": distribution.version,
            "license": distribution.metadata.get("License-Expression")
                or distribution.metadata.get("License"),
            "project_urls": distribution.metadata.get_all("Project-URL", []),
        })
        for relative in distribution.files or []:
            text = str(relative).lower()
            is_notice = relative.name.lower().startswith(
                ("license", "licence", "copying", "notice", "copyright", "authors")
            )
            if is_notice or ".dist-info/licenses/" in text:
                source = distribution.locate_file(relative)
                if source.is_file():
                    if ".dist-info/" in str(relative):
                        license_path = str(relative).split(".dist-info/", 1)[1]
                    else:
                        license_path = str(relative)
                    if ".." in Path(license_path).parts:
                        continue
                    destination = args.licenses / "dependencies" / name / license_path
                    destination.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copyfile(source, destination)
    model_files = {}
    for path in sorted((args.resources / "model").iterdir()):
        if path.is_file():
            digest = hashlib.sha256()
            with path.open("rb") as file:
                for block in iter(lambda: file.read(1024 * 1024), b""):
                    digest.update(block)
            model_files[path.name] = {"bytes": path.stat().st_size, "sha256": digest.hexdigest()}
    build_path = Path(sys.base_prefix) / "BUILD"
    build = build_path.read_text().strip() if build_path.exists() else None
    wheel_tags = {}
    for package in ["mlx", "mlx-metal", "mlx-lm", "tokenizers"]:
        wheel = metadata.distribution(package).read_text("WHEEL") or ""
        wheel_tags[package] = [line[5:] for line in wheel.splitlines() if line.startswith("Tag: ")]
    manifest = {
        "implementation": "EggIME independently implemented candidate log-likelihood scorer",
        "model": {"repository": MODEL_ID, "revision": MODEL_REVISION,
                  "source": f"https://huggingface.co/{MODEL_ID}/tree/{MODEL_REVISION}",
                  "license": "Apache-2.0", "license_repository": "Qwen/Qwen2.5-0.5B",
                  "license_revision": base_revision, "files": model_files},
        "python": sys.version, "python_source": "https://github.com/astral-sh/python-build-standalone",
        "python_standalone_build": build,
        "python_standalone_release": f"https://github.com/astral-sh/python-build-standalone/releases/tag/{build}",
        "python_standalone_source_revision": PYTHON_SOURCE_REVISION,
        "python_standalone_notices": standalone_notices,
        "runtime_platform": "Apple silicon, macOS 26 or later (current MLX wheel minimum)",
        "wheel_tags": wheel_tags,
        "packages": sorted(dependencies, key=lambda x: x["name"].lower()),
    }
    (args.resources / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    (args.licenses / "sources.json").write_text(json.dumps(manifest, indent=2) + "\n")


if __name__ == "__main__":
    main()
