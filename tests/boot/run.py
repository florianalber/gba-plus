#!/usr/bin/env python3
"""Check the start of a game: the BIOS is skipped, the CPU gets the state the BIOS
would hand over, RAM is cleared, and nothing depends on the clocks before the start.
Also check that a Memory knows its Game Pak while sound plays, and that a state
which is loaded brings back all the CPU, DMA and timer registers and the memories
(tb_state_roundtrip with the program in state_program, at 1x and at 3x fast forward).
tb_turbo runs the same program with CPU turbo: more rounds, the same timer and
frame times, and a state that holds one moment."""

from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

FLAGS = ["--std=08", "-frelaxed"]

# The picture drawer does not matter here and GHDL rejects some of its port ranges.
DRAWER_STUB = """
architecture arch of gba_gpu_drawer is
begin
   bitmapdrawmode <= '0'; vram_block_mode <= '0'; drawer_ready <= '1';
   pixel_out_x <= 0; pixel_out_y <= 0; pixel_out_addr <= 0;
   pixel_out_data <= (others => '0'); pixel_out_we <= '0';
   VRAM_Lo_dataout <= (others => '0'); VRAM_Hi_dataout <= (others => '0');
   OAMRAM_PROC_dataout <= (others => '0');
   PALETTE_BG_dataout <= (others => '0'); PALETTE_OAM_dataout <= (others => '0');
end architecture;
"""


def simulate(ghdl: str, work: str, run: tuple[str, ...]) -> bool:
    top, stop, *generics = run
    result = subprocess.run(
        [ghdl, "-r", *FLAGS, top, *generics, "--ieee-asserts=disable", f"--stop-time={stop}"],
        cwd=work, capture_output=True, text=True)
    output = result.stdout + result.stderr
    print(output, end="")
    # "gba_cpu:" begins the notes of the CPU about the memories that hold the
    # registers of the other modes (see gba_cpu.vhd); none may come up here
    return result.returncode == 0 and "PASS" in output and "gba_cpu:" not in output


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ghdl", default=shutil.which("ghdl") or "ghdl")
    args = parser.parse_args()
    here = Path(__file__).resolve().parent
    gba = here.parents[1] / "src/fpga/gba"
    with tempfile.TemporaryDirectory() as work:
        def ghdl(*cmd: str) -> None:
            subprocess.run([args.ghdl, *cmd], cwd=work, check=True, stderr=subprocess.DEVNULL
                           if cmd[0] == "-m" else None)

        drawer = (gba / "gba_gpu_drawer.vhd").read_text(encoding="utf-8")
        stub = Path(work) / "drawer_stub.vhd"
        stub.write_text(re.split(r"^architecture ", drawer, flags=re.M)[0] + DRAWER_STUB,
                        encoding="utf-8")

        memories = [f for f in gba.glob("Sync*.vhd") if f.name != "SyncRamDualByteEnable.vhd"]
        core = [f for f in gba.glob("*.vhd")
                if not f.name.startswith("Sync") and f.name != "gba_gpu_drawer.vhd"]
        ghdl("-i", *FLAGS, "--work=MEM", *map(str, memories), str(here / "sim_ram_byteenable.vhd"))
        ghdl("-i", *FLAGS, *map(str, core), str(stub),
             str(here / "tb_boot_skip.vhd"), str(here / "tb_boot_core.vhd"),
             str(here / "tb_cart_state.vhd"), str(here / "tb_state_roundtrip.vhd"),
             str(here / "tb_turbo.vhd"))
        shutil.copy(here / "state_program/rom.hex", work)
        # bench, stop time, generics
        runs = [("tb_boot_skip", "50ms"), ("tb_boot_core", "200ms"), ("tb_cart_state", "200ms"),
                ("tb_state_roundtrip", "400ms"), ("tb_state_roundtrip", "400ms", "-gSPEED=3"),
                ("tb_turbo", "300ms")]
        for top in dict.fromkeys(run[0] for run in runs):
            try:
                ghdl("-m", *FLAGS, top)
            except subprocess.CalledProcessError:
                subprocess.run([args.ghdl, "-m", *FLAGS, top], cwd=work)
                return 1
        # Each run takes minutes on one CPU core, so they run side by side.
        with ThreadPoolExecutor() as pool:
            passed = list(pool.map(lambda run: simulate(args.ghdl, work, run), runs))
        for run, ok in zip(runs, passed):
            if not ok:
                print(f"boot test FAILED ({' '.join(run)})")
        if not all(passed):
            return 1
    print("boot tests passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
