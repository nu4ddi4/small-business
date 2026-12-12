"""Exercise both puzzle routes with real local ENet and WebSocket connections and synthetic controls."""

import argparse
from contextlib import ExitStack
import os
import re
from pathlib import Path
import secrets
import socket
import subprocess
import tempfile
import time

PROJECT = Path(__file__).resolve().parents[1]


def launch(stack, command, log):
    home = log.parent / log.stem
    home.mkdir()
    # Each client keeps user:// in its own folder: XDG on Linux, APPDATA on Windows.
    env = dict(os.environ, XDG_DATA_HOME=str(home), XDG_CONFIG_HOME=str(home), XDG_CACHE_HOME=str(home),
               APPDATA=str(home))
    with log.open("w", encoding="utf-8") as output:
        process = subprocess.Popen(command, stdout=output, stderr=subprocess.STDOUT, env=env)
    stack.callback(stop, process)
    return process


def stop(process):
    if process.poll() is None:
        process.terminate()
        try:
            process.wait(timeout=3)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait(timeout=3)


def wait_for(process, log, marker):
    deadline = time.monotonic() + 12
    while time.monotonic() < deadline:
        if marker in log.read_text(encoding="utf-8", errors="replace"):
            return
        if process.poll() is not None:
            break
        time.sleep(0.05)
    raise RuntimeError(f"Missing {marker} in {log.name}")


def saved_connection(root, name, port, key):
    """The client keeps the room it joined in user://client.cfg."""
    path = root / name / "TinyOfficePrototype" / "client.cfg"
    if not path.exists():
        raise RuntimeError(f"{name} did not remember its connection ({path})")
    text = path.read_text(encoding="utf-8")
    if f"1_port={port}" not in text or f'1_key="{key}"' not in text:
        raise RuntimeError(f"{name} saved unexpected connection settings:\n{text}")


def scenario(godot, root, role, transport):
    websocket = transport == "websocket"
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM if websocket else socket.SOCK_DGRAM) as probe:
        probe.bind(("127.0.0.1", 0))
        port = probe.getsockname()[1]
    address = f"ws://127.0.0.1:{port}/play" if websocket else "127.0.0.1"
    saved_port = 443 if websocket else port
    key = secrets.token_hex(18)
    config = root / "server.cfg"
    config.touch(mode=0o600)
    config.write_text(f'[server]\ntransport="{transport}"\nbind_address="127.0.0.1"\nport={port}\nroom_key="{key}"\n')
    base = [godot, "--headless", "--path", str(PROJECT), "--max-fps", "60"]
    client = base + ["--script", "res://tests/expedition_client.gd", "--", str(port), key]
    with ExitStack() as stack:
        server_log = root / "server.log"
        primary_log = root / "primary.log"
        partner_log = root / "partner.log"
        server = launch(stack, base + ["--", "--server", "--config", str(config)], server_log)
        wait_for(server, server_log, "TINY_OFFICE_READY")
        primary = launch(stack, client + [role, address], primary_log)
        if role == "primary":
            wait_for(primary, primary_log, "EXPEDITION_TEST checkpoint")
            found = re.search(r"ROOM_CODE=([A-Z0-9]{6})", primary_log.read_text(encoding="utf-8", errors="replace"))
            if not found:
                raise RuntimeError("The primary did not print its room code")
            partner = launch(stack, client + ["partner", address, found.group(1)], partner_log)
            if partner.wait(timeout=100) != 0:
                raise RuntimeError("Partner failed")
            saved_connection(root, "partner", saved_port, key)
        if primary.wait(timeout=240 if role == "solo" else 100) != 0:
            raise RuntimeError("Primary client failed")
        saved_connection(root, "primary", saved_port, key)
        logs = [path.read_text(encoding="utf-8", errors="replace") for path in root.glob("*.log")]
        if any("ERROR:" in log for log in logs):
            raise RuntimeError("Godot reported an error")
        print(primary_log.read_text(encoding="utf-8", errors="replace").strip())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default="godot")
    args = parser.parse_args()
    for role, transport in (("solo", "enet"), ("primary", "enet"), ("primary", "websocket")):
        with tempfile.TemporaryDirectory(prefix="small-business-expedition-") as temp:
            root = Path(temp)
            try:
                scenario(args.godot, root, role, transport)
            except BaseException:
                for log in root.glob("*.log"):
                    print(f"--- {log.name} ---\n{log.read_text(encoding='utf-8', errors='replace')}")
                raise


if __name__ == "__main__":
    main()
