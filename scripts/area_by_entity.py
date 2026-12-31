#!/usr/bin/env python3
"""Print how many LUTs and registers each module takes, from a Quartus synthesis report.

Reads the table "Analysis & Synthesis Resource Utilization by Entity" in
ap_core.map.rpt. Each line shows the module with everything below it and, in
brackets, the module alone. benchmarks/area.md explains how to get the report
and what the numbers of v0.5.0 were.
"""

from __future__ import annotations

import argparse
import re
from pathlib import Path

TITLE = "Analysis & Synthesis Resource Utilization by Entity"


def rows(report: str):
    """Yield (depth, name, LUTs, registers, memory bits, DSP blocks) for every module."""
    lines = report.splitlines()
    start = next(i for i, line in enumerate(lines) if line.startswith("; ") and TITLE in line)
    header_seen = False
    for line in lines[start + 1:]:
        if line.startswith("+"):
            continue
        if not line.startswith(";"):
            if header_seen:
                return
            continue
        columns = line.split(";")[1:-1]
        if not header_seen:
            header_seen = True
            continue
        name = columns[0].rstrip()
        depth = (len(name) - len(name.lstrip())) // 3
        yield (depth, name.strip(), *(column.strip() for column in columns[1:5]))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("report", type=Path, nargs="?",
                        default=Path("src/fpga/build/output_files/ap_core.map.rpt"))
    parser.add_argument("--depth", type=int, default=3, help="levels below the top module (default 3)")
    parser.add_argument("--min-luts", type=int, default=100,
                        help="leave out modules with fewer LUTs (default 100)")
    args = parser.parse_args()
    report = args.report.read_text(encoding="utf-8", errors="replace")
    for wanted in ("Estimate of Logic utilization", "Combinational ALUT usage for logic",
                   "Dedicated logic registers", "Total block memory bits"):
        found = re.search(rf"^; ({re.escape(wanted)}[^;]*); ([^;]+);", report, flags=re.M)
        if found:
            print(f"{found.group(1).strip()}: {found.group(2).strip()}")
    print(f"\n{'module':60} {'LUTs (alone)':>14} {'registers':>14} {'RAM bits':>9} {'DSP':>4}")
    for depth, name, luts, registers, bits, dsp in rows(report):
        total = re.match(r"\d+", luts)
        if depth > args.depth or (total and int(total.group()) < args.min_luts):
            continue
        print(f"{'  ' * depth + name:60.60} {luts:>14} {registers:>14} {bits:>9} {dsp:>4}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
