#!/usr/bin/env python3
"""Check the link port: two serial modules on a cable model exchange words in
multi-player mode at all four speeds, a module without a cable reads as before,
and a console whose clock stops for as long as a rewind snapshot takes loses the
word. Because of that the core must keep fast forward, rewind and CPU turbo off
while a link is up; core_top.sv is checked for these three gates."""

from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

FLAGS = ["--std=08", "-frelaxed"]
SOURCES = ["proc_bus_gba.vhd", "reggba_serial.vhd", "gba_serial.vhd"]

# What core_top.sv must hold while link_hold is high.
GATES = (
    (r"wire\s+fast_forward\s*=\s*\(cart_ff_hold\s*\|\s*link_hold\)\s*\?\s*1'b0\s*:",
     "fast forward and slow motion are off"),
    (r"\.ctrl_idle\s*\(\s*ss_ctrl_idle\b[^)]*&\s*~link_hold\s*\)",
     "rewind takes no snapshot and does not step back"),
    (r"\.GBA_cputurbo\s*\(\s*cpu_turbo_s\b[^)]*&\s*~link_hold\s*\)",
     "CPU turbo is off"),
    (r"link_hold\s*<=\s*link_active\s*\|\s*\(\|link_hold_count\)\s*;",
     "the hold starts with the link and outlasts it"),
)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ghdl", default=shutil.which("ghdl") or "ghdl")
    args = parser.parse_args()
    here = Path(__file__).resolve().parent
    root = here.parents[1]
    gba = root / "src/fpga/gba"

    top = (root / "src/fpga/core/core_top.sv").read_text(encoding="utf-8")
    for pattern, meaning in GATES:
        if not re.search(pattern, top, flags=re.DOTALL):
            print(f"link test FAILED: core_top.sv lost a gate ({meaning} during a link)")
            return 1

    with tempfile.TemporaryDirectory() as work:
        subprocess.run([args.ghdl, "-a", *FLAGS, *(str(gba / name) for name in SOURCES),
                        str(here / "tb_link.vhd")], cwd=work, check=True)
        subprocess.run([args.ghdl, "-e", *FLAGS, "tb_link"], cwd=work, check=True,
                       stderr=subprocess.DEVNULL)
        result = subprocess.run(
            [args.ghdl, "-r", *FLAGS, "tb_link", "--ieee-asserts=disable", "--stop-time=2000ms"],
            cwd=work, capture_output=True, text=True)
        output = result.stdout + result.stderr
        print(output, end="")
        if result.returncode != 0 or "PASS link" not in output:
            print("link test FAILED")
            return 1
    print("link tests passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
