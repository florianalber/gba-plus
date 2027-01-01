MEMORY { rom : ORIGIN = 0x8000000, LENGTH = 64K }
SECTIONS { .text : { *(.start) *(.text*) *(.rodata*) . = ALIGN(4); } > rom }
