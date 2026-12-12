"""Relay voice between two headless clients through a local server, over ENet and WebSocket."""

import argparse
from contextlib import ExitStack
import os
import re
from pathlib import Path
import secrets
import socket
import subprocess
import sys
import tempfile
import time

PROJECT = Path(__file__).resolve().parents[1]


def launch(stack, command, log):
    home = log.parent / log.stem
    home.mkdir()
    env = dict(os.environ, XDG_DATA_HOME=str(home), XDG_CONFIG_HOME=str(home), XDG_CACHE_HOME=str(home), APPDATA=str(home))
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
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        if marker in log.read_text(encoding="utf-8", errors="replace"):
            return
        if process.poll() is not None:
            break
        time.sleep(0.05)
    raise RuntimeError(f"Missing {marker} in {log.name}:\n" + log.read_text(encoding="utf-8", errors="replace"))


def room_code(log):
    """The first client makes the room and prints its code; the second joins with it."""
    found = re.search(r"ROOM_CODE=([A-Z0-9]{6})", log.read_text(encoding="utf-8", errors="replace"))
    if not found:
        raise RuntimeError(f"No room code in {log.name}")
    return found.group(1)


def scenario(godot, root, transport):
    websocket = transport == "websocket"
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM if websocket else socket.SOCK_DGRAM) as probe:
        probe.bind(("127.0.0.1", 0))
        port = probe.getsockname()[1]
    address = f"ws://127.0.0.1:{port}/play" if websocket else "127.0.0.1"
    key = secrets.token_hex(18)
    config = root / "server.cfg"
    config.write_text(f'[server]\ntransport="{transport}"\nbind_address="127.0.0.1"\nport={port}\nroom_key="{key}"\n')
    base = [godot, "--headless", "--path", str(PROJECT), "--max-fps", "60"]
    with ExitStack() as stack:
        server_log = root / "server.log"
        server = launch(stack, base + ["--", "--server", "--config", str(config)], server_log)
        wait_for(server, server_log, "TINY_OFFICE_READY")
        client = base + ["--script", "res://tests/voice_client.gd", "--", str(port), key]
        listener_log = root / "listener.log"
        talker_log = root / "talker.log"
        listener = launch(stack, client + ["listener", address], listener_log)
        wait_for(listener, listener_log, "VOICE_TEST listener ready")
        code = room_code(listener_log)
        talker = launch(stack, client + ["talker", address, code], talker_log)
        for name, process in (("talker", talker), ("listener", listener)):
            code = process.wait(timeout=60)
            if code != 0:
                print(f"{transport} {name} exit code {code}")
                raise RuntimeError(f"{transport} {name} failed:\n" + (root / f"{name}.log").read_text(encoding="utf-8", errors="replace"))
        logs = {path.name: path.read_text(encoding="utf-8", errors="replace") for path in root.glob("*.log")}
        for name, log in logs.items():
            if "ERROR:" in log:
                raise RuntimeError(f"Godot reported an error in {transport} {name}:\n{log}")
        if any("voice" in line.lower() for line in logs["server.log"].splitlines()
               if not line.startswith("TINY_OFFICE_STATS ")):
            raise RuntimeError("The server touched the voice codec:\n" + logs["server.log"])
        print(next(line for line in logs["listener.log"].splitlines() if "first_speech_ms=" in line))
        print(f"{transport}: " + next(line for line in logs["listener.log"].splitlines() if "VOICE_TEST passed" in line))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default="godot")
    parser.add_argument("--repeat", type=int, default=1)
    args = parser.parse_args()
    if args.repeat < 1:
        parser.error("--repeat must be positive")
    for _ in range(args.repeat):
        for transport in ("enet", "websocket"):
            with tempfile.TemporaryDirectory(prefix=f"voice-{transport}-") as temp:
                scenario(args.godot, Path(temp), transport)
    print("VOICE_TEST passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
