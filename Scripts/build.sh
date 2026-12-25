#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build dist
stage=$(mktemp -d "$PWD/.build/release.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Vail.app"
Scripts/icon.sh
mkdir -p "$app"/Contents/{MacOS,Resources}
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string local.spire.vail "$app/Contents/Info.plist"
plutil -replace CFBundleExecutable -string Vail "$app/Contents/Info.plist"
cp Resources/Vail.icns "$app/Contents/Resources/"
cp Resources/Icons/*.png "$app/Contents/Resources/"
swiftc -parse-as-library -Osize -whole-module-optimization -target "$(uname -m)-apple-macosx14.0" -module-name Vail Vail/*.swift Shared/*.swift -o "$app/Contents/MacOS/Vail"
codesign --force --sign - --options runtime --timestamp=none "$app"
codesign --verify --deep --strict "$app"
# Mark the Chinese resource names as UTF-8 for third-party extractors too.
python3 - "$stage" <<'PY'
import shutil, sys
stage = sys.argv[1]
shutil.make_archive(stage + "/Vail", "zip", stage, "Vail.app")
PY
if [[ -d dist/Vail.app ]]; then mv dist/Vail.app "$stage/previous.app"; fi
mv "$app" dist/Vail.app
mv "$stage/Vail.zip" dist/Vail.zip
du -sh dist/Vail.app dist/Vail.zip
