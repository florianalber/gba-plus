#!/bin/sh
# Unit test of the loading screen and the indicator. Needs iverilog. Leaves PPM pictures in $OUT
# (default /tmp/overlay), converted to PNG if python3 with PIL is there.
set -e
cd "$(dirname "$0")"
OUT=${OUT:-/tmp/overlay}
mkdir -p "$OUT"
SRC="$(pwd)/../../src/fpga/core"
TB="$(pwd)/tb_screen_overlay.sv"
iverilog -g2012 -o "$OUT/tb" "$TB" "$SRC/screen_overlay.sv" "$SRC/screen_overlay_rom.sv"
(cd "$OUT" && vvp tb | grep -E "^(ok|FAIL|PASS)") | tee "$OUT/log"
grep -q '^PASS' "$OUT/log"
python3 -c "
import glob,sys
from PIL import Image
for p in glob.glob('$OUT/*.ppm'):
    im=Image.open(p); im.resize((im.width*4,im.height*4),Image.NEAREST).save(p[:-4]+'.png')
" 2>/dev/null || true
