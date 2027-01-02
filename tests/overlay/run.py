#!/usr/bin/env python3
"""Unit test of the core's own pictures (screen_overlay.sv), built as GBA Plus builds it:
240x160 fixed, megabytes on the loading screen, the signature "GBA+".

With --out the frames it renders stay there as PPM pictures."""

from __future__ import annotations

import argparse
import shutil
import subprocess
import tempfile
from pathlib import Path

TEST_DIR = Path(__file__).resolve().parent
REPO_ROOT = TEST_DIR.parents[1]
SOURCES = ["src/fpga/core/screen_overlay.sv", "src/fpga/core/screen_overlay_rom.sv"]
PARAMS = ("W=240", "H=160", "GBA=1", "TN=12", "SIGN=1", "MBYTES=1", "FIX=1")


def resolve_tool(explicit: str | None, name: str) -> str:
    candidate = explicit or shutil.which(name)
    if not candidate:
        raise RuntimeError(f"{name} was not found; pass --{name} explicitly")
    return str(Path(candidate).resolve())


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--iverilog")
    parser.add_argument("--vvp")
    parser.add_argument("--out", help="folder for the rendered frames (default: a temporary one)")
    args = parser.parse_args()
    iverilog = resolve_tool(args.iverilog, "iverilog")
    vvp = resolve_tool(args.vvp, "vvp")

    with tempfile.TemporaryDirectory() as tmp:
        out = Path(args.out).resolve() if args.out else Path(tmp)
        out.mkdir(parents=True, exist_ok=True)
        binary = str(out / "tb_screen_overlay.vvp")
        command = [iverilog, "-g2012", "-o", binary]
        for param in PARAMS:
            command += ["-P", f"tb.{param}"]
        command += [str(TEST_DIR / "tb_screen_overlay.sv"), *(str(REPO_ROOT / s) for s in SOURCES)]
        print("+", " ".join(command), flush=True)
        subprocess.run(command, cwd=REPO_ROOT, check=True)
        result = subprocess.run([vvp, "-n", binary, "-none"], cwd=out, capture_output=True, text=True)
        print(result.stdout, end="", flush=True)
        if result.returncode != 0 or "\nPASS\n" not in "\n" + result.stdout:
            print(result.stderr)
            raise RuntimeError("tb_screen_overlay failed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
