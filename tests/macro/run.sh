#!/bin/sh
# Unit test of the macro player: converts case1.txt with tools/macro/macro.js
# (needs node), plays it in iverilog and compares the button log.
set -e
cd "$(dirname "$0")"
OUT=${OUT:-/tmp/macro}
mkdir -p "$OUT"
SRC="$(pwd)/../../src/fpga"
node -e '
const m = require("../../tools/macro/macro.js");
const r = m.macroToWords(require("fs").readFileSync("case1.txt", "utf8"));
if (r.errors.length) { console.error(r.errors.join("\n")); process.exit(1); }
console.log(r.steps.concat([0]).map(w => w.toString(16).padStart(8, "0")).join("\n"));
' > "$OUT/words.hex"
iverilog -g2012 -o "$OUT/tb" tb_macro_player.sv "$SRC/core/macro_player.sv" "$SRC/apf/common.v"
(cd "$OUT" && vvp tb) | grep -E "^(F[0-9]|done|after)" > "$OUT/log"
cat "$OUT/log"
diff -u expected.log "$OUT/log" && echo PASS
