#!/bin/bash
# 既存のMMロゴを、macOSが必要とする各解像度へ変換する。
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
icon_dir="$(mktemp -d -t mmviewer-icon)"
trap 'rm -rf "$icon_dir"' EXIT
mkdir -p "$icon_dir/AppIcon.iconset"
source_image="$root/design/icon-candidates/2026-09-05/02-mm-ribbon.png"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$source_image" --out "$icon_dir/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" "$source_image" --out "$icon_dir/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icon_dir/AppIcon.iconset" -o "$root/src/macos/resources/AppIcon.icns"
