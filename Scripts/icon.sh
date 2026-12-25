#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source_icon=Design/图标/琥珀.png
output=.build/Vail.iconset
mkdir -p "$output" Resources
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$source_icon" --out "$output/icon_${size}x${size}.png" >/dev/null
  sips -z "$((size * 2))" "$((size * 2))" "$source_icon" --out "$output/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$output" -o Resources/Vail.icns
mkdir -p Resources/Icons
for image in Design/图标/*.png; do
  sips -z 512 512 "$image" --out "Resources/Icons/$(basename "$image")" >/dev/null
done
