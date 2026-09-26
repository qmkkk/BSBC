#!/usr/bin/env python3
"""Regenerate the accepted BSBC figures from the frozen CSV inputs."""
from __future__ import annotations

import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def main() -> int:
    for number in range(1, 7):
        directory = ROOT / "figures" / f"Fig{number}"
        script = directory / f"figure_{number}.py"
        print(f"[figure {number}] {script.relative_to(ROOT)}", flush=True)
        subprocess.run([sys.executable, script.name], cwd=directory, check=True)
    print("PASS: regenerated Fig. 1-6")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

