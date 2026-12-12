"""Local server regressions. Long-running load, churn and soak tests are opt-in."""

import argparse
from contextlib import ExitStack
import json
from pathlib import Path
import select
import socket
import tempfile
import time

from test_rooms import PROJECT, launch, wait_for


def relay(proxy, server, client, log):
    """Drop both directions for each requested period, including ENet acknowledgements."""
    deadline = time.monotonic() + 150
    blocked_until = 0
    address = None
    drops = []
    with log.open(encoding="utf-8") as output:
        while client.poll() is None:
            if time.monotonic() > deadline:
                raise TimeoutError(f"Recovery timed out after {drops}")
            for line in output.readlines():
                if line.startswith("DROP "):
                    seconds = int(line.split()[1])
                    drops.append(seconds)
                    blocked_until = time.monotonic() + seconds
            if select.select([proxy], [], [], 0.005)[0]:
                packet, sender = proxy.recvfrom(65535)
                if sender != server:
                    address = sender
                if time.monotonic() >= blocked_until and address is not None:
                    proxy.sendto(packet, address if sender == server else server)
    if drops != [1, 3, 5, 8, 23] or log.read_text(encoding="utf-8").count("RECOVERED ") != 5:
        raise RuntimeError(f"Missing recovery after {drops}")


def scenario(godot, mode, rooms, seconds):
    with tempfile.TemporaryDirectory(prefix="tiny-office-server-") as temp, ExitStack() as stack:
        root = Path(temp)
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
            probe.bind(("127.0.0.1", 0))
            address = probe.getsockname()
        config = root / "server.cfg"
        config.write_text(f'[server]\nbind_address="127.0.0.1"\nport={address[1]}\n', encoding="utf-8")
        base = [godot, "--headless", "--path", str(PROJECT), "--max-fps", "60"]
        server_log = root / "server.log"
        log = root / "client.log"
        server = launch(stack, base + ["--", "--server", "--config", str(config)], server_log)
        wait_for(server, server_log, "TINY_OFFICE_READY")
        if mode == "outage":
            proxy = stack.enter_context(socket.socket(socket.AF_INET, socket.SOCK_DGRAM))
            proxy.bind(("127.0.0.1", 0))
            client = launch(stack, base + ["--script", "res://tests/outage_client.gd", "--",
                                           str(proxy.getsockname()[1])], log)
            relay(proxy, address, client, log)
        else:
            client = launch(stack, base + ["--script", "res://tests/server_load.gd", "--",
                                           str(address[1]), str(rooms), str(seconds)], log)
        if client.wait(timeout=seconds + rooms * 4 + 60) != 0:
            raise RuntimeError("Server exercise failed: " + log.read_text(encoding="utf-8")[-1000:])
        wait_for(server, server_log, r"TINY_OFFICE_ROOM_CLOSED rooms=0\b")
        output = server_log.read_text(encoding="utf-8")
        if server.poll() is not None or "ERROR:" in output or "ERROR:" in log.read_text(encoding="utf-8"):
            raise RuntimeError("Server exited or Godot reported an error")
        if output.count("TINY_OFFICE_ROOM_CLOSED ") != rooms:
            raise RuntimeError("Not all rooms closed")
        if seconds:
            stats = [json.loads(line.split(" ", 1)[1]) for line in output.splitlines()
                     if line.startswith("TINY_OFFICE_STATS ")]
            # Exclude the first window reaching capacity, which can contain the ramp-up.
            full = [s for s in stats if s["active"] == rooms and s["players"] == 2 * rooms][1:]
            if len(full) < max(1, seconds // 60 - 1):
                raise RuntimeError("Missing full-load statistics")
            peak = max(s["p95_us"] for s in full)
            memory = [s["memory_bytes"] for s in full]
            print(f"{rooms} rooms: worst p95={peak}us memory={memory[0]}..{memory[-1]} peak={max(memory)}")
            if peak > 16667:
                raise RuntimeError("Physics tick budget exceeded")
            if mode == "soak" and min(memory) <= 0:
                raise RuntimeError("Godot did not supply memory samples")
            if mode == "soak" and memory[-1] - memory[0] > 8 * 1024 * 1024:
                raise RuntimeError("Memory grew by more than 8 MiB after warm-up")
        print(f"{mode} passed rooms={rooms}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default="godot")
    parser.add_argument("--mode", choices=["outage", "load", "churn", "soak"], default="outage")
    args = parser.parse_args()
    scenarios = {"outage": [(1, 0)] * 5, "churn": [(100, 0)],
                 "load": [(count, 130) for count in (1, 8, 16, 32)], "soak": [(32, 7200)]}
    for rooms, seconds in scenarios[args.mode]:
        scenario(args.godot, args.mode, rooms, seconds)


if __name__ == "__main__":
    main()
