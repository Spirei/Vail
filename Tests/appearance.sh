#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -whole-module-optimization Tests/AccentTests.swift Vail/Accent.swift -o .build/appearance
.build/appearance
