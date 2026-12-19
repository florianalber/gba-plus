#!/usr/bin/env python3
"""Run Game Pak bus regressions (ROM copy and live save access)."""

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


def run(command: list[str]) -> None:
    print("+", " ".join(command), flush=True)
    subprocess.run(command, cwd=REPO_ROOT, check=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--iverilog")
    parser.add_argument("--vvp")
    args = parser.parse_args()
    iverilog = resolve_tool(args.iverilog, "iverilog")
    vvp = resolve_tool(args.vvp, "vvp")

    cases = (
        ("rom-then-open-bus", ()),
        ("slow-loader", ("tb_cart_bus.STALL=1",)),
        ("mirrored-rom", ("tb_cart_bus.MIRROR=1", "tb_cart_bus.ROM_HALFWORDS=128")),
        ("no-cartridge", ("tb_cart_bus.NO_CART=1",)),
    )
    build_dir = Path(tempfile.mkdtemp(prefix="gba-plus-cart-"))
    try:
        for name, parameters in cases:
            output = build_dir / f"{name}.vvp"
            command = [iverilog, "-g2012", "-Wall", "-s", "tb_cart_bus"]
            for parameter in parameters:
                command.extend(("-P", parameter))
            command.extend(
                (
                    "-o",
                    str(output),
                    str(REPO_ROOT / "src/fpga/core/cart_bus.sv"),
                    str(TEST_DIR / "tb_cart_bus.sv"),
                )
            )
            run(command)
            result = subprocess.run(
                [vvp, str(output)], cwd=REPO_ROOT, capture_output=True, text=True
            )
            print(result.stdout, end="")
            if result.returncode != 0 or "CART BUS PASS" not in result.stdout:
                print(result.stderr, file=sys.stderr)
                raise RuntimeError(f"case {name} failed")
        for name, flash in (("save-import-sram", 0), ("save-import-flash-128k", 1)):
            output = build_dir / f"{name}.vvp"
            run(
                [
                    iverilog, "-g2012", "-Wall", "-s", "tb_cart_save_import",
                    "-P", f"tb_cart_save_import.FLASH={flash}",
                    "-o", str(output),
                    str(REPO_ROOT / "src/fpga/core/cart_bus.sv"),
                    str(REPO_ROOT / "src/fpga/core/cart_save_import.sv"),
                    str(TEST_DIR / "tb_cart_save_import.sv"),
                ]
            )
            result = subprocess.run(
                [vvp, str(output)], cwd=REPO_ROOT, capture_output=True, text=True
            )
            print(result.stdout, end="")
            if result.returncode != 0 or "SAVE IMPORT PASS" not in result.stdout:
                print(result.stderr, file=sys.stderr)
                raise RuntimeError(f"case {name} failed")
    finally:
        shutil.rmtree(build_dir, ignore_errors=True)
    print("Game Pak bus regressions passed.")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, RuntimeError, subprocess.CalledProcessError) as error:
        print(f"reset-drain test failure: {error}", file=sys.stderr)
        raise SystemExit(1)
