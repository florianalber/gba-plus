#!/usr/bin/env python3
"""Run the raster phase-lock, picture brightness, screen format and time text regressions for the video path."""

from __future__ import annotations

import argparse
import shutil
import subprocess
import tempfile
from pathlib import Path

TEST_DIR = Path(__file__).resolve().parent
REPO_ROOT = TEST_DIR.parents[1]
TOP = "tb_video_adapter_lock"
ADAPTER_SOURCES = ["src/fpga/core/screen_overlay.sv", "src/fpga/core/screen_overlay_rom.sv",
                   "src/fpga/core/picture_dim.sv"]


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
    parser.add_argument("--ghdl")
    parser.add_argument("--iverilog")
    parser.add_argument("--vvp")
    args = parser.parse_args()
    iverilog = resolve_tool(args.iverilog, "iverilog")
    vvp = resolve_tool(args.vvp, "vvp")

    # START_LINE 20: raster ~1 frame late, lock by lengthening frames.
    # START_LINE 206: raster ~23 lines late, lock by shortening frames.
    cases = (("lengthen", ("START_LINE=20",)), ("shorten", ("START_LINE=206",)))
    with tempfile.TemporaryDirectory() as tmp:
        for name, params in cases:
            out = str(Path(tmp) / f"{name}.vvp")
            cmd = [iverilog, "-g2012", "-o", out]
            for p in params:
                cmd += ["-P", f"{TOP}.{p}"]
            cmd += [str(TEST_DIR / f"{TOP}.sv"), "src/fpga/core/video_adapter.sv",
                    *ADAPTER_SOURCES]
            run(cmd)
            run([vvp, "-n", out, "-none"])
        for top, sources in (("tb_picture_dim", ["src/fpga/core/picture_dim.sv"]),
                             ("tb_video_adapter_dim", ["src/fpga/core/video_adapter.sv", *ADAPTER_SOURCES]),
                             ("tb_video_adapter_time", ["src/fpga/core/video_adapter.sv", *ADAPTER_SOURCES])):
            out = str(Path(tmp) / f"{top}.vvp")
            run([iverilog, "-g2012", "-o", out, str(TEST_DIR / f"{top}.sv"), *sources])
            result = subprocess.run([vvp, "-n", out, "-none"], cwd=REPO_ROOT, capture_output=True, text=True)
            print(result.stdout, end="", flush=True)
            if result.returncode != 0 or "\nPASS\n" not in "\n" + result.stdout:
                print(result.stderr)
                raise RuntimeError(f"{top} failed")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
