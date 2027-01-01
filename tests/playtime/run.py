#!/usr/bin/env python3
"""Run the test bench of the clock, session time and total play time (play_clock.sv)."""

from __future__ import annotations

import argparse
import shutil
import subprocess
import tempfile
from pathlib import Path

TEST_DIR = Path(__file__).resolve().parent
REPO_ROOT = TEST_DIR.parents[1]
BENCHES = (("tb_play_clock", ["src/fpga/core/play_clock.sv"]),)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--iverilog")
    parser.add_argument("--vvp")
    args = parser.parse_args()
    iverilog = args.iverilog or shutil.which("iverilog")
    vvp = args.vvp or shutil.which("vvp")
    if not iverilog or not vvp:
        parser.error("iverilog and vvp must both be available")

    with tempfile.TemporaryDirectory() as tmp:
        for top, sources in BENCHES:
            out = str(Path(tmp) / f"{top}.vvp")
            subprocess.run([iverilog, "-g2012", "-o", out, str(TEST_DIR / f"{top}.sv"), *sources],
                           cwd=REPO_ROOT, check=True)
            result = subprocess.run([vvp, "-n", out, "-none"], cwd=REPO_ROOT, capture_output=True, text=True)
            print(result.stdout, end="", flush=True)
            if result.returncode != 0 or "\nPASS\n" not in "\n" + result.stdout:
                print(result.stderr)
                raise RuntimeError(f"{top} failed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
