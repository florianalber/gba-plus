#!/usr/bin/env python3
"""Run raster phase-lock, frame blending and color correction regressions for the video path."""

from __future__ import annotations

import argparse
import shutil
import subprocess
import tempfile
from pathlib import Path

TEST_DIR = Path(__file__).resolve().parent
REPO_ROOT = TEST_DIR.parents[1]
TOP = "tb_video_adapter_lock"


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
    ghdl = resolve_tool(args.ghdl, "ghdl")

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
                    "src/fpga/core/screen_overlay.sv", "src/fpga/core/screen_overlay_rom.sv"]
            run(cmd)
            run([vvp, "-n", out, "-none"])

        # Frame blending with the previous frame in PSRAM: moving and static picture.
        for name, params in (("blend", ()), ("blend-static", ("STATIC=1",))):
            out = str(Path(tmp) / f"{name}.vvp")
            cmd = [iverilog, "-g2012", "-o", out]
            for p in params:
                cmd += ["-P", f"tb_frame_blend.{p}"]
            cmd += [str(TEST_DIR / "tb_frame_blend.sv"), str(TEST_DIR / "psram_async_model.sv"),
                    "src/fpga/core/video_adapter.sv", "src/fpga/core/frame_blend_psram.sv",
                    "src/fpga/core/screen_overlay.sv", "src/fpga/core/screen_overlay_rom.sv"]
            run(cmd)
            run([vvp, "-n", out, "-none"])

        # Color correction behind the framebuffer (VHDL, so GHDL).
        work = ["--std=08", f"--workdir={tmp}"]
        run([ghdl, "-a", *work, "src/fpga/gba/gba_gpu_colorshade.vhd",
             str(TEST_DIR / "tb_colorshade.vhd")])
        run([ghdl, "--elab-run", *work, "tb_colorshade", "--assert-level=error"])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
