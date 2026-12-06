#!/usr/bin/env python3
"""Run the rewind regressions (SDRAM channel 3, snapshot capture, copy-on-write, rewind steps)."""

from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

TEST_DIR = Path(__file__).resolve().parent
REPO_ROOT = TEST_DIR.parents[1]


def resolve_tool(explicit: str | None, name: str) -> str:
    candidate = explicit or shutil.which(name)
    if not candidate:
        raise RuntimeError(f"{name} was not found; pass --{name} explicitly")
    return str(Path(candidate).resolve())


def simulator_copy_of_sdram(target: Path) -> None:
    """Icarus rejects 'inout reg'. Give the simulator a copy with the pin split
    into a wire and the driving register; the synthesised source stays as is."""
    source = (REPO_ROOT / "src/fpga/core/sdram_pocket.sv").read_text(encoding="utf-8")
    replacements = (
        ("    inout  reg  [15:0] dram_dq,\n", "    inout  wire [15:0] dram_dq_pin,\n"),
        ("    dq_reg <= dram_dq;\n", "    dq_reg <= dram_dq_pin;\n"),
        (
            "reg  [12:0] sd_addr;\n",
            "reg  [15:0] dram_dq;\nassign dram_dq_pin = dram_dq;\nreg  [12:0] sd_addr;\n",
        ),
    )
    for old, new in replacements:
        if source.count(old) != 1:
            raise RuntimeError(f"sdram_pocket.sv changed, simulator shim no longer applies: {old!r}")
        source = source.replace(old, new)
    target.write_text(source, encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--iverilog")
    parser.add_argument("--vvp")
    parser.add_argument("--quick", action="store_true", help="one configuration only")
    args = parser.parse_args()

    iverilog = resolve_tool(args.iverilog, "iverilog")
    vvp = resolve_tool(args.vvp, "vvp")

    cases = [
        ("typical", ()),
        ("busy-game", ("tb_rewind.EW_WRITE_GAP=4", "tb_rewind.ROM_READ_GAP=2", "tb_rewind.SEED=7")),
        ("fast-fetch-ring-wrap-dense-display-off",
         ("tb_rewind.ENTRY_FETCH=1", "tb_rewind.CAPTURES=6", "tb_rewind.SEED=3",
          "tb_rewind.RATE=3", "tb_rewind.FRAME_CLOCKS=0")),
    ]
    if args.quick:
        cases = cases[:1]

    with tempfile.TemporaryDirectory(prefix="rewind-test-") as tmp:
        sdram = Path(tmp) / "sdram_pocket_sim.sv"
        simulator_copy_of_sdram(sdram)
        for name, params in cases:
            image = Path(tmp) / f"tb_rewind_{name}.vvp"
            command = [iverilog, "-g2012", "-o", str(image), "-s", "tb_rewind"]
            for param in params:
                command += ["-P", param]
            command += [
                str(TEST_DIR / "tb_rewind.sv"),
                str(TEST_DIR / "sdram_model.sv"),
                str(sdram),
                str(REPO_ROOT / "src/fpga/core/rewind_ctrl.sv"),
            ]
            print("+", " ".join(command), flush=True)
            subprocess.run(command, cwd=REPO_ROOT, check=True)
            print(f"== rewind: {name}", flush=True)
            result = subprocess.run([vvp, "-n", str(image)], cwd=REPO_ROOT, check=True,
                                    capture_output=True, text=True)
            print(result.stdout, end="", flush=True)
            if "PASS tb_rewind" not in result.stdout or "ERROR" in result.stdout:
                print(f"rewind regression failed: {name}", file=sys.stderr)
                return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
