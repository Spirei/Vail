import os
import pathlib
import plistlib
import socket
import subprocess
import sys
import threading


def echo(listener, udp):
    while True:
        if udp:
            data, addr = listener.recvfrom(8)
            listener.sendto(data, addr)
        else:
            conn, _ = listener.accept()
            with conn:
                conn.settimeout(3)
                try:
                    data = conn.recv(8)
                    if data:
                        conn.sendall(data)
                except OSError:
                    pass


def receive_pids(listener, root):
    # Keep a connection log independent of the fixture's sandbox and IPC.
    while True:
        conn, _ = listener.accept()
        with conn:
            conn.settimeout(3)
            try:
                with conn.makefile("rb") as reader:
                    pid = reader.read(32)
                if pid.isdigit():
                    (root / ("received-" + pid.decode("ascii"))).touch()
            except OSError:
                pass


ports = []
for family, host in [(socket.AF_INET, "127.0.0.1"), (socket.AF_INET6, "::1")]:
    for udp in [False, True]:
        sock = socket.socket(family, socket.SOCK_DGRAM if udp else socket.SOCK_STREAM)
        sock.bind((host, 0))
        if not udp:
            sock.listen()
        ports.append(str(sock.getsockname()[1]))
        threading.Thread(target=echo, args=(sock, udp), daemon=True).start()

root = pathlib.Path(sys.argv[1])
gui = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
gui.bind(("127.0.0.1", 0))
gui.listen()
threading.Thread(target=receive_pids, args=(gui, root), daemon=True).start()

app = root / "Vail Test.app"
info = dict(CFBundleIdentifier='local.spire.vail.fixture', CFBundleName='Vail Test', CFBundlePackageType='APPL',
            CFBundleExecutable='Fixture', LSUIElement=True, VailPort=gui.getsockname()[1])
(app / 'Contents/Info.plist').write_bytes(plistlib.dumps(info))
modes = {"0": (False,), "1": (True,), "both": (False, True)}[os.getenv("TEST_APP_SANDBOX", "both")]
for index, sandboxed in enumerate(modes):
    options = []
    if sandboxed:
        entitlements = root / "Test.entitlements"
        entitlements.write_bytes(plistlib.dumps({"com.apple.security.app-sandbox": True, "com.apple.security.network.client": True}))
        options = ["--entitlements", str(entitlements)]
    subprocess.run(["codesign", "-s", "-", "-f", *options, str(app)], check=True)
    subprocess.run([str(root / 'integration'), str(root), 'sandboxed' if sandboxed else 'regular',
                    *(ports if index == 0 else [])], timeout=80, check=True)
