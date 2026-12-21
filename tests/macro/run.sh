#!/bin/sh
# Unit test of the macro player. Needs iverilog. Prints the button log.
set -e
cd "$(dirname "$0")"
OUT=${OUT:-/tmp/macro}
mkdir -p "$OUT"
SRC="$(pwd)/../../src/fpga"
iverilog -g2012 -o "$OUT/tb" tb_macro_player.sv "$SRC/core/macro_player.sv" "$SRC/apf/common.v"
vvp "$OUT/tb"
