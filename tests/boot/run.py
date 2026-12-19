#!/usr/bin/env python3
"""Check that a reset hands the CPU the post-BIOS state (BIOS intro skipped)."""

from __future__ import annotations

import argparse
import shutil
import subprocess
import tempfile
from pathlib import Path


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ghdl", default=shutil.which("ghdl") or "ghdl")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2]
    gba = root / "src/fpga/gba"
    flags = ["--std=08", "-frelaxed"]
    with tempfile.TemporaryDirectory() as work:
        def ghdl(*cmd: str) -> None:
            subprocess.run([args.ghdl, *cmd], cwd=work, check=True)

        ghdl("-a", *flags, "--work=MEM", str(gba / "SyncRamDual.vhd"))
        ghdl("-a", *flags, str(gba / "proc_bus_gba.vhd"), str(gba / "reg_savestates.vhd"),
             str(gba / "gba_savestates.vhd"), str(root / "tests/boot/tb_boot_skip.vhd"))
        ghdl("-e", *flags, "tb_boot_skip")
        result = subprocess.run([args.ghdl, "-r", *flags, "tb_boot_skip", "--stop-time=100us"],
                                cwd=work, capture_output=True, text=True)
        print(result.stdout + result.stderr, end="")
        if result.returncode != 0 or "PASS" not in result.stdout + result.stderr:
            print("boot skip test FAILED")
            return 1
    print("boot skip test passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
