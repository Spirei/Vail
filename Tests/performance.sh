#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -parse-as-library -Osize -whole-module-optimization -target "$(uname -m)-apple-macosx14.0" \
  -module-name VailBench Vail/{AppStore,Application,OfflineLauncher,InputSwitch}.swift Shared/ProcessIdentity.swift \
  Tests/Performance.swift -o .build/performance
.build/performance
