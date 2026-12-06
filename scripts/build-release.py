#!/usr/bin/env python3
"""Build a release asset from the version and build number in pubspec.yaml."""

import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import zipfile


ROOT = Path(__file__).resolve().parent.parent


def build_version():
    content = (ROOT / "pubspec.yaml").read_text(encoding="utf-8")
    match = re.search(r"^version: (\d+\.\d+\.\d+)\+([1-9]\d*)$", content, re.MULTILINE)
    if not match:
        raise SystemExit("Expected version: MAJOR.MINOR.PATCH+BUILD in pubspec.yaml")
    return match.groups()


def run(command):
    subprocess.run(command, cwd=ROOT, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("platform", choices=("ios", "android", "linux", "windows"))
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--xcross", default="xcross")
    args = parser.parse_args()
    version, build = build_version()
    defines = [f"--dart-define=WARP_APP_VERSION={version}", f"--dart-define=WARP_APP_BUILD={build}"]
    stem = f"WarpScout-X-{version}"
    flutter = shutil.which("flutter")
    if flutter is None:
        raise SystemExit("Flutter must be on PATH")
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)

    if args.platform == "ios":
        run([args.xcross, "flutter", "build", "--release", "--ipa", "--no-pub",
             "--build-name", version, "--build-number", build, *defines])
        shutil.copyfile(ROOT / "build/xcross-ios/warpscout_x.ipa", out / f"{stem}.ipa")
    elif args.platform == "android":
        signing = ("WARPSCOUT_ANDROID_KEYSTORE", "WARPSCOUT_ANDROID_STORE_PASSWORD")
        if not all(os.environ.get(key) for key in signing):
            raise SystemExit("Android release signing credentials are required")
        run([flutter, "build", "apk", "--release", "--split-per-abi",
             "--target-platform", "android-arm64", "--no-pub", *defines])
        shutil.copyfile(ROOT / "build/app/outputs/flutter-apk/app-arm64-v8a-release.apk",
                        out / f"{stem}-android-arm64.apk")
    else:
        run([flutter, "build", args.platform, "--release", "--no-pub", *defines])
        if args.platform == "linux":
            bundle = ROOT / "build/linux/x64/release/bundle"
            with tarfile.open(out / f"{stem}-linux-x64.tar.gz", "w:gz") as archive:
                archive.add(bundle, arcname=stem)
        else:
            bundle = ROOT / "build/windows/x64/runner/Release"
            with zipfile.ZipFile(out / f"{stem}-windows-x64.zip", "w", zipfile.ZIP_DEFLATED) as archive:
                for file in sorted(bundle.rglob("*")):
                    if file.is_file() and file.suffix.lower() not in {".pdb", ".lib", ".exp"}:
                        archive.write(file, Path(stem) / file.relative_to(bundle))


if __name__ == "__main__":
    main()
