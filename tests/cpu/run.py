#!/usr/bin/env python3
"""Run gba_cpu alone on the program in program/ (tb_cpu_program): instructions
whose result the program leaves in memory and the bench compares with the table
of expected words in the program. The memory answers after a random number of
clocks, so each seed gives the instructions another timing."""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

FLAGS = ["--std=08", "-frelaxed"]
SOURCES = ["proc_bus_gba.vhd", "reg_savestates.vhd", "gba_cpu.vhd"]
SEEDS = (1, 2, 3, 4)


def simulate(ghdl: str, work: Path, seed: int) -> tuple[bool, str]:
    result = subprocess.run(
        [ghdl, "-r", *FLAGS, "tb_cpu_program", f"-gSEED={seed}", "--ieee-asserts=disable"],
        cwd=work, capture_output=True, text=True)
    output = result.stdout + result.stderr
    # "gba_cpu:" begins the notes of the CPU about its memories (see tests/trace/README.md)
    return result.returncode == 0 and "PASS" in output and "FAIL" not in output and "gba_cpu:" not in output, output


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ghdl", default=shutil.which("ghdl") or "ghdl")
    args = parser.parse_args()
    here = Path(__file__).resolve().parent
    gba = here.parents[1] / "src/fpga/gba"
    with tempfile.TemporaryDirectory() as top:
        work = Path(top)
        files = [str(gba / name) for name in SOURCES] + [str(here / "tb_cpu_program.vhd")]
        subprocess.run([args.ghdl, "-a", *FLAGS, *files], cwd=work, check=True)
        subprocess.run([args.ghdl, "-e", *FLAGS, "tb_cpu_program"], cwd=work, check=True)
        shutil.copy(here / "program/rom.hex", work)
        with ThreadPoolExecutor(max_workers=os.cpu_count() or 1) as pool:
            results = list(pool.map(lambda seed: simulate(args.ghdl, work, seed), SEEDS))
    failed = False
    for seed, (passed, output) in zip(SEEDS, results):
        if not passed:
            print(output, end="")
            print(f"cpu program test FAILED: seed {seed}")
            failed = True
    if failed:
        return 1
    print(f"cpu program tests passed ({len(SEEDS)} timings)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
