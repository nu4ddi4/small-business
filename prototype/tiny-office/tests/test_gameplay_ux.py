"""Run the headless checks for the expedition HUD, alerts and result screen."""

import argparse
import os
from pathlib import Path
import subprocess
import sys
import tempfile

PROJECT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default="godot")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="gameplay-ux-") as temp:
        home = Path(temp)
        env = dict(os.environ, XDG_DATA_HOME=str(home), XDG_CONFIG_HOME=str(home), XDG_CACHE_HOME=str(home), APPDATA=str(home))
        result = subprocess.run(
            [args.godot, "--headless", "--path", str(PROJECT), "--script", "res://tests/gameplay_ux.gd"],
            capture_output=True,
            encoding="utf-8",
            errors="replace",
            env=env,
            timeout=180,
        )
        output = result.stdout + result.stderr
        if result.returncode != 0 or "GAMEPLAY_UX_TEST passed" not in output:
            print(output)
            print(f"gameplay ux test failed with exit code {result.returncode}")
            return 1
        if "ERROR" in output:
            print(output)
            print("gameplay ux test logged engine errors")
            return 1
    print("GAMEPLAY_UX_TEST passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
