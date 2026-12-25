#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# The Finder export uses the macOS icon mask and margins. Feeding the
# in-app artwork to IconServices directly can add a second grey tile.
source_icon=Design/访达图标.png
mkdir -p .build
tmp="$(mktemp -d "$PWD/.build/icons.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
output="$tmp/Vail.iconset"
mkdir -p "$output" Resources
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$source_icon" --out "$output/icon_${size}x${size}.png" >/dev/null
  sips -z "$((size * 2))" "$((size * 2))" "$source_icon" --out "$output/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$output" -o "$tmp/Vail.icns"
mkdir -p "$tmp/Icons" Resources/Icons
for image in Design/图标/*.png; do
  sips -z 512 512 "$image" --out "$tmp/Icons/$(basename "$image")" >/dev/null
done
mv "$tmp/Vail.icns" Resources/Vail.icns
mv "$tmp/Icons/"*.png Resources/Icons/
