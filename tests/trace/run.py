#!/usr/bin/env python3
"""Check modules against their recorded behaviour. Each bench drives one module
with random but repeatable traffic and writes every change of its outputs to a
file, which must have the recorded hash. The hashes were recorded before the
module was rewritten to save space, so a difference means the rewrite changed
what the module does."""

from __future__ import annotations

import argparse
import hashlib
import os
import shutil
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

FLAGS = ["--std=08", "-frelaxed"]

# For each bench: the sources under src/fpga/gba in compile order, the sha256
# (first 16 digits) of the trace for the seeds 1, 2, 3, ..., and what else the
# simulator needs for this bench.
# The hashes were recorded with the modules of v0.5.0, except where it says otherwise.
BENCHES = {
    # wave memory in registers
    "tb_sound_ch3": (
        ["proc_bus_gba.vhd", "reggba_sound.vhd", "gba_sound_ch3.vhd"],
        ("115421f6ddc0d13f", "82376107d37e9776", "8139bbe844ab8883", "d4abf4298bcad24f"),
        [],
    ),
    # four adders for each address
    "tb_dma_trace": (
        ["proc_bus_gba.vhd", "reggba_dma.vhd", "reg_savestates.vhd", "gba_dma_module.vhd", "gba_dma.vhd"],
        ("e1fcce4e75850f39", "d6dd1ad16c84907b", "cb01871bfd2fcb75", "5c9b566915e87730"),
        [],
    ),
    # an adder for each way of counting
    "tb_timer_trace": (
        ["proc_bus_gba.vhd", "reggba_timer.vhd", "reg_savestates.vhd", "gba_timer_module.vhd", "gba_timer.vhd"],
        ("a97facc1a438e161", "1f035a7faf52a2fa", "fe52a7330a47e5dd", "6a86354227f2de2a"),
        [],
    ),
    # an adder for each kind of sum in the ALU and for each step of a transfer
    # address; 27 registers for the registers of the other modes (now in small
    # memories). The CPU of v0.5.0 formed four sums as integers, which stops the
    # simulator above 16#7FFFFFFF#; the first hashes were recorded after these
    # four were written with signed numbers, which is the same hardware.
    # For the memories the bench had to change: it reads the registers of the
    # other modes only while the CPU stands still, with the read strobe and the
    # wait for "done" of gba_savestates. These hashes were recorded with that
    # bench and the CPU as it was before the memories (commit f220f83), which
    # gave the first hashes with the first bench. The CPU reports instruction
    # codes that it does not know, and the random program has some, so these
    # reports must not stop the run.
    # Two errors of that CPU in block transfers were corrected later (tests/cpu
    # has the test): with the S bit outside user and system mode it moved only
    # r13 and r14 correctly, and without writeback it stored the base register
    # changed. The random program has both, so the hashes are now those of the
    # CPU of f220f83 with the two corrections, which the CPU with the memories
    # and the corrections gives too.
    "tb_cpu_trace": (
        ["proc_bus_gba.vhd", "reg_savestates.vhd", "gba_cpu.vhd"],
        ("dd3bef8f83b58000", "fbb84698e07df4f9", "b1786375fd44c48f", "36dfd1e4c99fc175",
         "db06c05d08053269", "43b56e82bb1f05b9"),
        ["--assert-level=none"],
    ),
    # five sums for the address of a pixel in its tile
    "tb_mode0_trace": (
        ["gba_drawer_mode0.vhd"],
        ("1c55d2c14a73b5b8", "c9926b1e0ca2bce8", "82176b68d8f07536", "32eab9880840937b"),
        [],
    ),
}


def trace_hash(ghdl: str, work: Path, bench: str, seed: int, more: list[str]) -> tuple[str, str]:
    """Run one seed; returns the hash of the trace and the simulator's output."""
    trace = work / f"{bench}_{seed}.txt"
    result = subprocess.run(
        [ghdl, "-r", *FLAGS, bench, f"-gSEED={seed}", f"-gTRACE={trace.name}", "--ieee-asserts=disable", *more],
        cwd=work, capture_output=True, text=True)
    output = result.stdout + result.stderr
    # "gba_cpu:" begins the notes of the CPU about its memories (see README.md)
    if result.returncode != 0 or "PASS" not in output or "gba_cpu:" in output:
        return "", output
    return hashlib.sha256(trace.read_bytes()).hexdigest()[:16], output


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ghdl", default=shutil.which("ghdl") or "ghdl")
    parser.add_argument("--record", action="store_true", help="print the hashes instead of checking them")
    args = parser.parse_args()
    here = Path(__file__).resolve().parent
    gba = here.parents[1] / "src/fpga/gba"
    failed = False
    with tempfile.TemporaryDirectory() as top:
        jobs = []
        for bench, (sources, hashes, _) in BENCHES.items():
            work = Path(top) / bench
            work.mkdir()
            files = [str(gba / name) for name in sources] + [str(here / f"{bench}.vhd")]
            subprocess.run([args.ghdl, "-a", *FLAGS, *files], cwd=work, check=True)
            subprocess.run([args.ghdl, "-e", *FLAGS, bench], cwd=work, check=True)
            count = max(len(hashes), 4) if args.record else len(hashes)
            jobs += [(bench, seed, work) for seed in range(1, count + 1)]
        with ThreadPoolExecutor(max_workers=os.cpu_count() or 1) as pool:
            results = list(pool.map(lambda job: trace_hash(args.ghdl, job[2], job[0], job[1], BENCHES[job[0]][2]), jobs))
        for (bench, seed, _), (actual, output) in zip(jobs, results):
            expected = BENCHES[bench][1]
            if not actual:
                print(output, end="")
                print(f"trace test FAILED: {bench}, seed {seed}")
                failed = True
            elif args.record:
                print(f"{bench} seed {seed}: {actual}")
            elif actual != expected[seed - 1]:
                print(f"trace test FAILED: {bench}, seed {seed} gives {actual}, recorded {expected[seed - 1]}")
                failed = True
    if failed:
        return 1
    if not args.record:
        print(f"trace tests passed ({len(jobs)} random sequences for {len(BENCHES)} modules)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
