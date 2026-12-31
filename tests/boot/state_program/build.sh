#!/usr/bin/env bash
# Rebuilds rom.hex from main.c and start.s. Needs clang and lld; the tests use the
# checked-in rom.hex and do not run this.
set -euo pipefail
cd "$(dirname "$0")"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
flags="--target=armv4t-none-eabi -mcpu=arm7tdmi"
clang $flags -mthumb -O2 -ffreestanding -c main.c -o "$tmp/main.o"
clang $flags -c start.s -o "$tmp/start.o"
ld.lld -T l.ld "$tmp/start.o" "$tmp/main.o" -o "$tmp/rom.elf"
llvm-objcopy -O binary "$tmp/rom.elf" "$tmp/rom.bin"
python3 - "$tmp/rom.bin" <<'PY' > rom.hex
import struct, sys
data = open(sys.argv[1], "rb").read()
data += b"\0" * (-len(data) % 4)
for (word,) in struct.iter_unpack("<I", data):
    print(f"{word:08X}")
PY
echo "rom.hex: $(wc -l < rom.hex) words"
llvm-objdump -t "$tmp/rom.elf" | grep -E " (idle_loop|irq_handler|main)$" || true
