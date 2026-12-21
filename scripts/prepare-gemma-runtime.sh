#!/bin/sh
# Optional prefetch of Google's iOS library. Never fetch model weights.
set -eu
root=$(cd "$(dirname "$0")/../Packages/GemmaRuntime" && pwd)
if [ -d "$root/CLiteRTLM.xcframework" ]; then
    echo 'The iOS runtime is already present.'
    exit 0
fi
tmp=$(mktemp -d "${TMPDIR:-/tmp}/saunawise-runtime.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
archive=${1:-}
if [ -z "$archive" ]; then
    archive="$tmp/CLiteRTLM.zip"
    url=$(awk -F'"' '/url: "https:/{print $2}' "$root/Package.swift")
    curl --fail --silent --show-error --location --proto '=https' "$url" -o "$archive"
fi
expected=$(awk -F'"' '/checksum: "/ { print $2 }' "$root/Package.swift")
actual=$(shasum -a 256 "$archive" | awk '{print $1}')
[ -n "$expected" ] && [ "$expected" = "$actual" ] || { echo 'Runtime checksum mismatch.' >&2; exit 1; }
unzip -q "$archive" -d "$tmp"
mv "$tmp/CLiteRTLM.xcframework" "$root/"
echo 'Verified and prepared the iOS runtime.'
