"""Run several rooms on one open server: create, join by code, refuse a wrong code, keep rooms apart."""

import argparse
from contextlib import ExitStack
from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import tempfile
import time

PROJECT = Path(__file__).resolve().parents[1]


def launch(stack, command, log, home=None):
    home = home or log.parent / log.stem
    home.mkdir(exist_ok=True)
    # Each player has a user folder of its own, on Linux and on Windows.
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


def wait_for(process, log, pattern):
    deadline = time.monotonic() + 20
    while time.monotonic() < deadline:
        found = re.search(pattern, log.read_text(encoding="utf-8", errors="replace"))
        if found:
            return found
        if process.poll() is not None:
            break
        time.sleep(0.05)
    raise RuntimeError(f"Missing {pattern} in {log.name}:\n" + log.read_text(encoding="utf-8", errors="replace"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default="godot")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="rooms-") as temp, ExitStack() as stack:
        root = Path(temp)
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
            probe.bind(("127.0.0.1", 0))
            port = probe.getsockname()[1]
        config = root / "server.cfg"
        # No room key: an open server, where only room codes keep games apart.
        config.write_text(f'[server]\nbind_address="127.0.0.1"\nport={port}\nroom_key=""\nmax_rooms=8\nnotice="오늘 밤 11시 점검"\n', encoding="utf-8")
        base = [args.godot, "--headless", "--path", str(PROJECT), "--max-fps", "60"]
        server_log = root / "server.log"
        server = launch(stack, base + ["--verbose", "--", "--server", "--config", str(config)], server_log)
        wait_for(server, server_log, r"TINY_OFFICE_READY .*open=true")
        client = base + ["--script", "res://tests/rooms_client.gd", "--", str(port)]
        logs = {name: root / f"{name}.log" for name in ("host", "solo", "guest", "stranger", "quick_a", "quick_b")}
        host = launch(stack, client + ["host"], logs["host"])
        host_code = wait_for(host, logs["host"], r"ROOM_CODE=([A-Z0-9]{6})").group(1)
        solo = launch(stack, client + ["solo"], logs["solo"])
        solo_code = wait_for(solo, logs["solo"], r"ROOM_CODE=([A-Z0-9]{6})").group(1)
        if host_code == solo_code:
            raise RuntimeError("Two rooms got the same code")
        guest = launch(stack, client + ["guest", host_code[:3].lower() + "-" + host_code[3:].lower()], logs["guest"])
        wrong = next(code for code in ("ZZZZZZ", "YYYYYY") if code not in (host_code, solo_code))
        stranger = launch(stack, client + ["stranger", wrong], logs["stranger"])
        quick_a = launch(stack, client + ["quick_a"], logs["quick_a"])
        quick_code = wait_for(quick_a, logs["quick_a"], r"ROOM_CODE=([A-Z0-9]{6})").group(1)
        if quick_code in (host_code, solo_code):
            raise RuntimeError("Quick join reused a private room")
        quick_b = launch(stack, client + ["quick_b", quick_code], logs["quick_b"])
        processes = {"host": host, "solo": solo, "guest": guest, "stranger": stranger, "quick_a": quick_a, "quick_b": quick_b}
        for name, process in processes.items():
            if process.wait(timeout=60) != 0:
                raise RuntimeError(f"{name} failed:\n" + logs[name].read_text(encoding="utf-8", errors="replace"))
        texts = {path.name: path.read_text(encoding="utf-8", errors="replace") for path in root.glob("*.log")}
        for name, text in texts.items():
            if "ERROR:" in text:
                raise RuntimeError(f"Godot reported an error in {name}:\n{text}")
        if texts["server.log"].count("TINY_OFFICE_ROOM ") != 6:
            raise RuntimeError("Expected three rooms made, two joins and one reconnect:\n" + texts["server.log"])
        if texts["server.log"].count("TINY_OFFICE_KICK ") != 1:
            raise RuntimeError("Expected one kick:\n" + texts["server.log"])
        # A game that ends without leaving comes back from the seat it saved on disk.
        logs["crash"] = root / "crash.log"
        crash = launch(stack, client + ["crash"], logs["crash"])
        crash_code = wait_for(crash, logs["crash"], r"ROOM_CODE=([A-Z0-9]{6})").group(1)
        if crash.wait(timeout=30) != 0:
            raise RuntimeError("crash failed:\n" + logs["crash"].read_text(encoding="utf-8", errors="replace"))
        logs["resume"] = root / "resume.log"
        resume = launch(stack, client + ["resume", crash_code], logs["resume"], root / "crash")
        if resume.wait(timeout=60) != 0:
            raise RuntimeError("resume failed:\n" + logs["resume"].read_text(encoding="utf-8", errors="replace"))
        # The notice and a maintenance stop change in server.cfg while the server runs.
        logs["watch"] = root / "watch.log"
        watch = launch(stack, client + ["watch"], logs["watch"])
        wait_for(watch, logs["watch"], r"ROOMS_TEST watch ready")
        original = config.read_text(encoding="utf-8")
        config.write_text(original + 'maintenance="2027-02-29 22:00"\n', encoding="utf-8")
        wait_for(server, server_log, "TINY_OFFICE_CONFIG_ERROR")
        modified = config.stat().st_mtime_ns
        stop_at = datetime.now(timezone.utc) + timedelta(seconds=14)
        config.write_text(original.replace("오늘 밤 11시 점검", "곧 점검합니다")
                          + f'maintenance="{stop_at:%Y-%m-%d %H:%M:%S} +00:00"\n', encoding="utf-8")
        os.utime(config, ns=(modified, modified))
        wait_for(server, server_log, "TINY_OFFICE_CONFIG_RECOVERED")
        wait_for(watch, logs["watch"], r"ROOMS_TEST watch countdown")
        logs["late"] = root / "late.log"
        late = launch(stack, client + ["late"], logs["late"])
        for name, process in (("late", late), ("watch", watch)):
            if process.wait(timeout=60) != 0:
                raise RuntimeError(f"{name} failed:\n" + logs[name].read_text(encoding="utf-8", errors="replace"))
        if server.wait(timeout=20) != 0:
            raise RuntimeError("The server did not stop cleanly for maintenance:\n" + server_log.read_text(encoding="utf-8", errors="replace"))
        texts = {path.name: path.read_text(encoding="utf-8", errors="replace") for path in root.glob("*.log")}
        for name, text in texts.items():
            if "ERROR:" in text:
                raise RuntimeError(f"Godot reported an error in {name}:\n{text}")
        if "ObjectDB instances" in texts["server.log"]:
            leaked = [line for line in texts["server.log"].splitlines() if "Leaked instance" in line]
            raise RuntimeError("Server leaked objects on shutdown: " + "\n".join(leaked[:20]))
        reports = [json.loads(line.split(" ", 1)[1]) for line in texts["server.log"].splitlines()
                   if line.startswith("TINY_OFFICE_STATS ")]
        if not reports or reports[-1]["shutdown"] != 1 or not sum(r["config_errors"] for r in reports):
            raise RuntimeError("Missing configuration failure or shutdown counters")
        if sum(r["rejoined"] for r in reports) < 1:
            raise RuntimeError("Missing successful rejoin")
        for marker in ("TINY_OFFICE_NOTICE ", "TINY_OFFICE_MAINTENANCE_PLANNED ", "TINY_OFFICE_MAINTENANCE rooms="):
            if marker not in texts["server.log"]:
                raise RuntimeError(f"Missing {marker} in the server log:\n" + texts["server.log"])
        if texts["server.log"].count("TINY_OFFICE_ROOM ") != 9:
            raise RuntimeError("Expected the crashed player's room, its return and the watcher's room:\n" + texts["server.log"])
        if any(code in texts["server.log"] for code in (host_code, solo_code, quick_code, crash_code)):
            raise RuntimeError("Server log contains a room invite")
        for name in list(processes) + ["crash", "resume", "watch", "late"]:
            print(next(line for line in texts[f"{name}.log"].splitlines() if "ROOMS_TEST passed" in line))
    print("ROOMS_TEST passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
