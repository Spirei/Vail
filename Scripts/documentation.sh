#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build Docs
tmp="$(mktemp -d "$PWD/.build/docs.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
app="$tmp/VailDocs.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Icons/*.png "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/"
plutil -replace CFBundleIdentifier -string local.spire.vail.docs "$app/Contents/Info.plist"
plutil -replace CFBundleExecutable -string VailDocs "$app/Contents/Info.plist"
swiftc -whole-module-optimization -D VAIL_DOCS Tests/Documentation.swift Vail/*.swift Shared/*.swift -o "$app/Contents/MacOS/VailDocs"
"$app/Contents/MacOS/VailDocs" "$PWD/Docs"
cp Resources/Icons/断网.png Docs/vail.png
