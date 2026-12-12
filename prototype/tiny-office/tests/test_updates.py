"""Verify update negotiation, legacy clients and verified downloads over loopback HTTPS."""

import argparse
from contextlib import ExitStack
import functools
import hashlib
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import re
import secrets
import shutil
import socket
import ssl
import subprocess
import tempfile
import threading

from test_expedition import PROJECT, launch, wait_for


class QuietHandler(SimpleHTTPRequestHandler):
    # Keep the connection open after the body: on Windows a TLS socket closed right after the
    # last byte can reset before the client has read it.
    protocol_version = "HTTP/1.1"

    def handle(self):
        # The game hangs up a kept-alive connection when it is done; that is not an error.
        try:
            super().handle()
        except (ConnectionResetError, ssl.SSLError):
            pass

    def log_message(self, _format, *_args):
        pass


def client_project(root, version, protocol=None):
    root.mkdir()
    for source in [*PROJECT.glob("*.gd"), PROJECT / "main.tscn"]:
        shutil.copy2(source, root)
    shutil.copytree(PROJECT / "tests", root / "tests", ignore=shutil.ignore_patterns("__pycache__"))
    # The test clients use the same imported visuals as the source project.
    shutil.copytree(PROJECT / "assets", root / "assets")
    shutil.copytree(PROJECT / ".godot" / "imported", root / ".godot" / "imported")
    shutil.copy2(PROJECT / ".godot" / "uid_cache.bin", root / ".godot" / "uid_cache.bin")
    settings = re.sub(r'^config/version=".*"$', f'config/version="{version}"',
                      (PROJECT / "project.godot").read_text(encoding="utf-8"), flags=re.MULTILINE)
    (root / "project.godot").write_text(
        settings + '\n[network]\ntls/certificate_bundle_override="res://test-ca.pem"\n', encoding="utf-8")
    shutil.copy2(root.parent / "test-ca.pem", root)
    if protocol:
        session = root / "session.gd"
        session.write_text(re.sub(r'^const PROTOCOL = ".*"$', f'const PROTOCOL = "{protocol}"',
                                 session.read_text(encoding="utf-8"), flags=re.MULTILINE), encoding="utf-8")


def run(godot, root):
    server_version = re.search(r'^config/version="([^"]+)"$', (PROJECT / "project.godot").read_text(encoding="utf-8"), re.M)[1]
    cert = root / "test-ca.pem"
    tls_key = root / "test-key.pem"
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
                    "-subj", "/CN=localhost", "-addext", "subjectAltName=IP:127.0.0.1",
                    "-keyout", str(tls_key), "-out", str(cert)], check=True, capture_output=True)
    current = root / "client-current"
    old = root / "client-old"
    mismatch = root / "client-mismatch"
    client_project(current, server_version)
    client_project(old, "0.3.0")
    newer = root / "client-newer"
    client_project(newer, "9.9.9")
    client_project(mismatch, "0.3.4", "tiny-office-6")
    public = root / "public"
    release = public / server_version
    release.mkdir(parents=True)
    payload = b"placeholder installer for update verification"
    package = release / f"tiny-office_{server_version}_amd64.deb"
    package.write_bytes(payload)
    # The same bytes stand in for the Windows build, so the test runs on either system.
    windows = release / "TinyOffice-Windows.zip"
    windows.write_bytes(payload)
    digest = hashlib.sha256(payload).hexdigest()
    manifest = root / "client-updates.json"
    manifest.write_text(json.dumps({"version": server_version, "assets": {
        "linux": {"file": package.name, "size": len(payload), "sha256": digest},
        "windows": {"file": windows.name, "size": len(payload), "sha256": digest},
    }}), encoding="utf-8")
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
        probe.bind(("127.0.0.1", 0))
        port = probe.getsockname()[1]
    key = secrets.token_hex(18)
    with ExitStack() as stack:
        https = stack.enter_context(ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(QuietHandler, directory=public)))
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.load_cert_chain(cert, tls_key)
        https.socket = tls.wrap_socket(https.socket, server_side=True)
        threading.Thread(target=https.serve_forever, daemon=True).start()
        stack.callback(https.shutdown)
        config = root / "server.cfg"
        config.touch(mode=0o600)
        config.write_text(f'[server]\nbind_address="127.0.0.1"\nport={port}\nroom_key="{key}"\n'
                          f'[updates]\nbase_url="https://127.0.0.1:{https.server_port}/{server_version}"\n'
                          f'manifest="{manifest.as_posix()}"\n', encoding="utf-8")
        server_log = root / "server.log"
        base = [godot, "--headless", "--max-fps", "60", "--path"]
        server = launch(stack, base + [str(PROJECT), "--", "--server", "--config", str(config)], server_log)
        wait_for(server, server_log, "TINY_OFFICE_READY")
        scenarios = [
            ("current", current), ("legacy-current", current),
            ("legacy-7", old), ("legacy-6", old), ("legacy-5", old), ("legacy-1", old), ("legacy-2", old),
            ("legacy-3", old), ("legacy-4", old), ("bad-key", old), ("skip", old),
            ("download", old), ("required", mismatch), ("newer", newer), ("bad-package", old),
        ]
        for role, project in scenarios:
            if role == "bad-package":
                package.write_bytes(b"x" * len(payload))
                windows.write_bytes(b"x" * len(payload))
            log = root / f"{role}.log"
            proof_key = secrets.token_hex(18) if role == "bad-key" else key
            client = launch(stack, base + [str(project), "--script", "res://tests/update_client.gd",
                                          "--", str(port), proof_key, role], log)
            if client.wait(timeout=14) != 0 or f"UPDATE_TEST passed {role}" not in log.read_text(encoding='utf-8', errors='replace'):
                raise RuntimeError(f"Update scenario failed: {role}")
            print(log.read_text(encoding='utf-8', errors='replace').strip())
        if any("ERROR:" in file.read_text(encoding='utf-8', errors='replace') for file in root.glob("*.log")):
            raise RuntimeError("Godot logged an error")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default="godot")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="tiny-office-update-") as temp:
        root = Path(temp)
        try:
            run(args.godot, root)
        except BaseException:
            for log in sorted(root.glob("*.log")):
                print(f"--- {log.name} ---\n{log.read_text(encoding='utf-8', errors='replace')}")
            raise


if __name__ == "__main__":
    main()
