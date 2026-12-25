#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
tmp="$(mktemp -d "$PWD/.build/controlled.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
app="$tmp/Control Test.app"
mkdir -p "$app/Contents/MacOS"
cat > "$tmp/main.swift" <<'SWIFT'
import AppKit
let app = NSApplication.shared
Timer.scheduledTimer(withTimeInterval: 50, repeats: false) { _ in NSApp.terminate(nil) }
app.run()
SWIFT
cat > "$app/Contents/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Control Test</string>
<key>CFBundleIdentifier</key><string>local.spire.vail.controllerfixture</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleExecutable</key><string>Fixture</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
swiftc "$tmp/main.swift" -o "$app/Contents/MacOS/Fixture"
codesign -s - -f "$app"
swiftc -whole-module-optimization Tests/Controller.swift Vail/{Application,OfflineLauncher,AppStore,InputSwitch}.swift Shared/ProcessIdentity.swift -o "$tmp/controller"
"$tmp/controller" "$app"
swiftc -whole-module-optimization Vail/InputSwitch.swift Vail/Application.swift Tests/InputSwitchTests.swift -o "$tmp/input"
"$tmp/input"
