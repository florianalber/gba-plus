#!/usr/bin/env bash
# Rebuilds rom.hex from program.s. Needs clang and lld; the test uses the
# checked-in rom.hex and does not run this.
set -euo pipefail
cd "$(dirname "$0")"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
clang --target=armv4t-none-eabi -mcpu=arm7tdmi -c program.s -o "$tmp/program.o"
ld.lld -T l.ld "$tmp/program.o" -o "$tmp/rom.elf"
llvm-objcopy -O binary "$tmp/rom.elf" "$tmp/rom.bin"
python3 - "$tmp/rom.bin" <<'PY' > rom.hex
import struct, sys
data = open(sys.argv[1], "rb").read()
data += b"\0" * (-len(data) % 4)
for (word,) in struct.iter_unpack("<I", data):
    print(f"{word:08X}")
PY
echo "rom.hex: $(wc -l < rom.hex) words"
