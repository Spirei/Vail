#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build dist
stage=$(mktemp -d "$PWD/.build/release.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Vail.app"
mkdir -p "$app"/Contents/{MacOS,Resources}
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string local.spire.vail "$app/Contents/Info.plist"
plutil -replace CFBundleExecutable -string Vail "$app/Contents/Info.plist"
cp Resources/Vail.icns "$app/Contents/Resources/"
cp Resources/Icons/*.png "$app/Contents/Resources/"
swiftc -parse-as-library -Osize -whole-module-optimization -target "$(uname -m)-apple-macosx14.0" -module-name Vail Vail/*.swift Shared/*.swift -o "$app/Contents/MacOS/Vail"
codesign --force --sign - --options runtime --timestamp=none "$app"
codesign --verify --deep --strict "$app"
python3 Scripts/package.py "$stage" dist
du -sh dist/Vail.app dist/Vail.zip
