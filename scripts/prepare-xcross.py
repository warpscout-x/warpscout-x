#!/usr/bin/env python3
"""Resolve the iPhoneOS SDK in the pinned objective_c build hook on Linux."""

import argparse
import hashlib
import json
from pathlib import Path


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("pub_cache", type=Path)
parser.add_argument("iphoneos_sdk", type=Path)
args = parser.parse_args()
sdk = args.iphoneos_sdk.absolute()
if not (sdk / "SDKSettings.json").is_file() or not sdk.name.startswith("iPhoneOS"):
    raise SystemExit("Expected the iPhoneOS SDK used by xcross")

hook = args.pub_cache / "hosted/pub.dev/objective_c-9.6.4/hook/build.dart"
original = "String sdkPath(CodeConfig codeConfig) {"
replacement = f"""{original}
  if (Platform.isLinux && codeConfig.targetOS == OS.iOS && codeConfig.iOS.targetSdk == IOSSdk.iPhoneOS) {{
    return {json.dumps(str(sdk))};
  }}"""
source = hook.read_text(encoding="utf-8")
if replacement not in source:
    expected = "8aa3018cbc51f28d8368819f86d3846ac5ddb972b738caa846ea7c47ba68b67a"
    if hashlib.sha256(hook.read_bytes()).hexdigest() != expected or source.count(original) != 1:
        raise SystemExit("Unexpected objective_c hook. Use a clean, isolated Pub cache.")
    hook.write_text(source.replace(original, replacement), encoding="utf-8")
