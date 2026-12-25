#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
tmp="$(mktemp -d "$PWD/.build/test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
fixture="$tmp/Vail Test.app"
mkdir -p "$fixture/Contents/MacOS"
mkdir -p "$tmp/RuleTest.app/Contents/MacOS"
swiftc -whole-module-optimization Tests/Rules.swift Shared/*.swift -o "$tmp/RuleTest.app/Contents/MacOS/check"
"$tmp/RuleTest.app/Contents/MacOS/check"
swiftc -whole-module-optimization Tests/Catalog.swift Vail/Application.swift -o "$tmp/catalog"
"$tmp/catalog"
clang -Wall -Werror Tests/Probe.c -o "$tmp/probe"
swiftc -whole-module-optimization Tests/Fixture.swift -o "$fixture/Contents/MacOS/Fixture"
swiftc -whole-module-optimization Tests/Integration.swift Vail/{Application,OfflineLauncher}.swift Shared/ProcessIdentity.swift -o "$tmp/integration"
python3 Tests/servers.py "$tmp"
