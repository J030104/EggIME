#!/usr/bin/env python3
"""Restore the exact optional AI assets shipped in the published macOS build."""
import argparse
import hashlib
from pathlib import Path
import shutil
import subprocess
import tempfile
import urllib.request

TAG = "v1.0.2-build.2026112404"
NAME = "EggIME-1.0.2-build.2026112404-macOS-arm64.zip"
SHA256 = "b2625cdff9d16002716ee723ab47403c4bc9b96d632ab8ccf93df9d191de187c"
URL = f"https://github.com/J030104/EggIME/releases/download/{TAG}/{NAME}"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, help="Use an already downloaded release ZIP")
    args = parser.parse_args()
    root = Path(__file__).resolve().parent.parent
    destination = root / "ResourcesAI"
    if any((destination / name).exists() for name in ("Python", "model")):
        parser.error("ResourcesAI/Python or model already exists; move it aside before restoring.")
    with tempfile.TemporaryDirectory(prefix="eggime-ai-") as temp:
        temp = Path(temp)
        archive = args.archive or temp / NAME
        if not args.archive:
            print("Downloading the published AI environment (about 400 MB)…", flush=True)
            urllib.request.urlretrieve(URL, archive)
        digest = hashlib.sha256()
        with archive.open("rb") as handle:
            for chunk in iter(lambda: handle.read(1024 * 1024), b""):
                digest.update(chunk)
        if digest.hexdigest() != SHA256:
            raise SystemExit("Release checksum mismatch; nothing extracted.")
        unpacked = temp / "unpacked"
        subprocess.run(["/usr/bin/ditto", "-x", "-k", str(archive.resolve()), str(unpacked)], check=True)
        matches = list(unpacked.glob("**/EggIME_EggIMECore.bundle/Resources/AI"))
        if len(matches) != 1:
            raise SystemExit("Expected AI resource bundle was not found.")
        for name in ("Python", "model"):
            shutil.copytree(matches[0] / name, destination / name, symlinks=True)
    print("Restored Python and model assets. Build with bash Scripts/build-app.sh")


if __name__ == "__main__":
    main()
