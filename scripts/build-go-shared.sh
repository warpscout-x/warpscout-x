#!/bin/sh
set -eu

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
    printf 'Usage: %s <linux-x64|android-arm64|windows-x64> [C compiler]\n' "$0" >&2
    exit 2
fi
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
case "$1" in
    linux-x64) export GOOS=linux GOARCH=amd64 CC="${2:-cc}"; library=libwarpscout.so ;;
    android-arm64) export GOOS=android GOARCH=arm64 CC="${2:-aarch64-linux-android24-clang}"; library=libwarpscout.so ;;
    windows-x64) export GOOS=windows GOARCH=amd64 CC="${2:-x86_64-w64-mingw32-gcc}"; library=warpscout.dll ;;
    *) printf 'Unsupported target: %s\n' "$1" >&2; exit 2 ;;
esac
export CGO_ENABLED=1
destination="$root/native/$1"
mkdir -p "$destination"
go -C "$root/core/warp" build -mod=readonly -buildvcs=false -trimpath \
    -ldflags=-w -buildmode=c-shared -o "$destination/$library" .
