#!/usr/bin/env python3
"""Run fast-forward audio (ff_audio_ola.sv) regressions."""

from __future__ import annotations

import argparse
import shutil
import subprocess
import tempfile
from pathlib import Path

TEST_DIR = Path(__file__).resolve().parent
REPO_ROOT = TEST_DIR.parents[1]
TOP = "tb_ff_audio_ola"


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

    cases = (("1.5x", ("SPEED=1",)), ("2x", ("SPEED=2",)), ("3x", ("SPEED=3",)))
    with tempfile.TemporaryDirectory() as tmp:
        for name, params in cases:
            out = str(Path(tmp) / f"{name}.vvp")
            cmd = [iverilog, "-g2012", "-o", out]
            for p in params:
                cmd += ["-P", f"{TOP}.{p}"]
            cmd += [str(TEST_DIR / f"{TOP}.sv"), "src/fpga/pocket/ff_audio_ola.sv"]
            run(cmd)
            run([vvp, "-n", out, "-none"])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
