MEMORY { rom : ORIGIN = 0x8000000, LENGTH = 256K  iw : ORIGIN = 0x3000000, LENGTH = 28K }
SECTIONS { .text : { *(.start) *(.text*) *(.rodata*) . = ALIGN(8); } > rom
 .iw : { iws = .; *(.iwram*) . = ALIGN(4); iwe = .; } > iw AT> rom
 iwl = LOADADDR(.iw);
 .bss (NOLOAD) : { *(.data*) *(.bss*) *(COMMON) } > iw }
