#!/bin/sh
set -eu

if [ "$#" -ne 3 ]; then
    printf 'Usage: %s <iPhoneOS SDK> <Swift bin directory> <Darwin linker>\n' "$0" >&2
    exit 2
fi
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
exports="$scratch/exports.txt"
archive="$scratch/libwarpscout.a"
sed -n 's|^//export |_|p' "$root/core/warp/main.go" > "$exports"
printf '%s\n' _WarpAccountSupportPath >> "$exports"
sh "$root/scripts/build-ios-go.sh" "$1" "$2" "$3" "$archive"
mkdir -p "$root/native/ios"
"$2/clang" -target arm64-apple-ios17.0 -isysroot "$1" -dynamiclib \
    -fuse-ld=lld --ld-path="$3" \
    -Xlinker -install_name -Xlinker @rpath/libwarpscout.dylib \
    -Xlinker -exported_symbols_list -Xlinker "$exports" \
    -Xlinker -force_load -Xlinker "$archive" "$root/native/account_path.m" \
    -framework Foundation -framework CoreFoundation -framework Security \
    -o "$root/native/ios/libwarpscout.dylib"
