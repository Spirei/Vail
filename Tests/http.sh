#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
tmp="$(mktemp -d "$PWD/.build/http.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
swiftc -whole-module-optimization Tests/HTTP.swift Vail/{Application,OfflineLauncher}.swift Shared/ProcessIdentity.swift -o "$tmp/HTTP"
python3 - "$tmp/HTTP" <<'PY'
from http.server import BaseHTTPRequestHandler, HTTPServer
import subprocess, sys, threading
received = []
class Echo(BaseHTTPRequestHandler):
    def do_GET(self):
        received.append(self.path)
        print("received", self.path, flush=True)
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"Vail")
    def log_message(self, *args):
        pass
s = HTTPServer(("127.0.0.1", 0), Echo)
threading.Thread(target=s.serve_forever, daemon=True).start()
subprocess.run([sys.argv[1], "http://127.0.0.1:%d/check" % s.server_port], check=True, timeout=45)
if received != ["/check/before", "/check/after"]:
    raise RuntimeError(f"Unexpected loopback requests {received!r}")
print("PASS listener received only the two unrestricted requests")
PY
