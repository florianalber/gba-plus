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
        # Save import for the SD backup: chip, contents, and whether the EEPROM
        # answers with ones where a chip may refuse a request.
        import_cases = (
            ("sram", 0, 0, 0),
            ("sram-empty", 0, 1, 0),
            ("flash-128k", 1, 0, 0),
            ("no-save-chip", 2, 0, 0),
            ("eeprom-512", 3, 0, 0),
            ("eeprom-512-empty", 3, 1, 0),
            ("eeprom-512-repeating", 3, 2, 0),
            ("eeprom-512-last-block", 3, 3, 0),
            ("eeprom-512-refusing", 3, 0, 1),
            ("eeprom-512-repeating-refusing", 3, 2, 1),
            ("eeprom-8k", 4, 0, 0),
            ("eeprom-8k-empty", 4, 1, 0),
            ("eeprom-8k-repeating", 4, 2, 0),
            ("eeprom-8k-last-block", 4, 3, 0),
            ("eeprom-8k-quarters-alike", 4, 4, 0),
            ("eeprom-8k-refusing", 4, 0, 1),
            ("eeprom-8k-last-block-refusing", 4, 3, 1),
            ("eeprom-8k-quarters-alike-refusing", 4, 4, 1),
            # a RAM behind a ROM that names a 128K Flash gets its bytes back
            ("ram-named-flash", 5, 0, 0),
            ("ram-named-flash-empty", 5, 1, 0),
            ("ram-named-flash-holds-command", 5, 5, 0),
            # "Protect Cartridge Save": nothing is sent to the save chip
            ("sram-protected", 0, 0, 0, 1),
            ("flash-128k-protected", 1, 0, 0, 1),
            ("ram-named-flash-protected", 5, 0, 0, 1),
            ("eeprom-512-protected", 3, 0, 0, 1),
            ("eeprom-8k-protected", 4, 0, 0, 1),
        )
        for name, chip, fill, refuse, *protect in import_cases:
            output = build_dir / f"save-import-{name}.vvp"
            run(
                [
                    iverilog, "-g2012", "-Wall", "-s", "tb_cart_save_import",
                    "-P", f"tb_cart_save_import.CHIP={chip}",
                    "-P", f"tb_cart_save_import.FILL={fill}",
                    "-P", f"tb_cart_save_import.REFUSE={refuse}",
                    "-P", f"tb_cart_save_import.PROTECT={protect[0] if protect else 0}",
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
                raise RuntimeError(f"case save-import-{name} failed")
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
