#!/usr/bin/env python3
import argparse
import plistlib
from pathlib import Path
from shutil import copyfile


parser = argparse.ArgumentParser(description="Package the Go archive for SwiftPM.")
parser.add_argument("archive", type=Path)
args = parser.parse_args()

archive = args.archive
header = archive.with_suffix(".h")
if not archive.is_file() or not header.is_file():
    parser.error("The Go archive and its generated header are required.")

app = Path(__file__).resolve().parents[1]
framework = app / "ios" / "WarpScout" / "WarpScoutCore.xcframework"
slice_dir = framework / "ios-arm64"
headers = slice_dir / "Headers"
headers.mkdir(parents=True, exist_ok=True)
copyfile(archive, slice_dir / "libWarpScoutCore.a")
copyfile(header, headers / "WarpScoutCore.h")
(headers / "module.modulemap").write_text(
    'module WarpScoutCore {\n    header "WarpScoutCore.h"\n    export *\n}\n'
)
with (framework / "Info.plist").open("wb") as file:
    plistlib.dump(
        {
            "CFBundlePackageType": "XFWK",
            "XCFrameworkFormatVersion": "1.0",
            "AvailableLibraries": [
                {
                    "LibraryIdentifier": "ios-arm64",
                    "LibraryPath": "libWarpScoutCore.a",
                    "HeadersPath": "Headers",
                    "SupportedArchitectures": ["arm64"],
                    "SupportedPlatform": "ios",
                }
            ],
        },
        file,
    )
print(framework)
