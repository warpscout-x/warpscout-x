#!/bin/sh
set -eu

if [ "$#" -ne 4 ]; then
    printf 'Usage: %s <iPhoneOS SDK> <Swift bin directory> <Darwin linker> <absolute output archive>\n' "$0" >&2
    exit 2
fi

sdk=$1
swift_bin=$2
darwin_linker=$3
archive=$4

if [ ! -f "$sdk/SDKSettings.json" ]; then
    printf 'iPhoneOS SDK settings file not found: %s\n' "$sdk/SDKSettings.json" >&2
    exit 2
fi

for executable in "$swift_bin/clang" "$swift_bin/llvm-ar" "$darwin_linker"; do
    if [ ! -f "$executable" ] || [ ! -x "$executable" ]; then
        printf 'Required executable not found or not executable: %s\n' "$executable" >&2
        exit 2
    fi
done

app_dir=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
export GOTOOLCHAIN=local GOOS=ios GOARCH=arm64 CGO_ENABLED=1
export CC="\"$swift_bin/clang\" -target arm64-apple-ios17.0 -isysroot \"$sdk\""
export CGO_LDFLAGS="-fuse-ld=lld \"--ld-path=$darwin_linker\""
export AR="$swift_bin/llvm-ar"

go -C "$app_dir/core/warp" build -mod=readonly -buildvcs=false -trimpath -buildmode=c-archive -o "$archive" .
