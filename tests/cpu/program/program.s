@ Test program for tb_cpu_program: block transfers with the S bit (STM and LDM
@ with "^") that move the registers of user mode while the CPU is in another
@ mode, in each mode that has registers of its own. The program only runs the
@ instructions and leaves what it saw in the RAM at OBSERVED; the bench compares
@ that with the table EXPECTED here, word by word.
@
@ What the ARM7TDMI does: with the S bit and without r15 in a load, the
@ transfer uses the registers of user mode. r0 to r7 exist once, r8 to r12 have
@ a second set in FIQ mode only, r13 and r14 have one in every mode but system.
@ A store with r15 in the list stores the address of the instruction plus 12.
@
@ The last part has the base register in the list. A store writes the base as
@ it was when it is the first register of the list or when the instruction
@ does not write the base back, and otherwise the base as it will be written
@ back. A load that loads the base does not write it back.
@
@ The CPU starts here in system mode. It runs in ARM state and reads and writes
@ whole words only, which is all the memory of the bench knows.

.equ OBSERVED, 0x03000000
.equ REPORT,   0x03000FF0     @ expected table, observed table, words, then the mark
.equ MARK,     0xC0DE0001

.equ SYS, 0xDF                @ CPSR with both interrupts off
.equ FIQ, 0xD1
.equ IRQ, 0xD2
.equ SVC, 0xD3
.equ ABT, 0xD7
.equ UND, 0xDB

.section .start,"ax"
.arm
.global _start
_start:
  b start

@ r1 to r12 = base + 1 to base + 12
.macro fill_low base
  ldr r1,=\base+1
  ldr r2,=\base+2
  ldr r3,=\base+3
  ldr r4,=\base+4
  ldr r5,=\base+5
  ldr r6,=\base+6
  ldr r7,=\base+7
  ldr r8,=\base+8
  ldr r9,=\base+9
  ldr r10,=\base+10
  ldr r11,=\base+11
  ldr r12,=\base+12
.endm

@ r8 to r12 = base + 8 to base + 12
.macro fill_high base
  ldr r8,=\base+8
  ldr r9,=\base+9
  ldr r10,=\base+10
  ldr r11,=\base+11
  ldr r12,=\base+12
.endm

.macro words_1_7 base
  .word \base+1, \base+2, \base+3, \base+4, \base+5, \base+6, \base+7
.endm

.macro words_8_12 base
  .word \base+8, \base+9, \base+10, \base+11, \base+12
.endm

@ ---- a store of the user registers in the mode `mode`; 17 words at `at`
@ user: r1 to r14 = 0x1111xx01 to 0x1111xx0E; the mode: r13, r14 = 0x2222xx0D, 0E;
@ FIQ also r8 to r12 = 0x3333xx08 to 0C
.macro store_test mode at
  msr cpsr_c,#SYS
  fill_low 0x11110000+(\mode<<8)
  ldr sp,=0x11110000+(\mode<<8)+13
  ldr lr,=0x11110000+(\mode<<8)+14
  msr cpsr_c,#\mode
  ldr sp,=0x22220000+(\mode<<8)+13
  ldr lr,=0x22220000+(\mode<<8)+14
  .if \mode == FIQ
  fill_high 0x33330000+(\mode<<8)
  .endif
  ldr r0,=\at
  stmia r0,{r0-r14}^
  nop
  add r0,r0,#60
store_pc_\mode:
  stmia r0,{r14,r15}^
  nop
.endm

.macro store_expected mode at
  .word \at
  words_1_7 0x11110000+(\mode<<8)
  words_8_12 0x11110000+(\mode<<8)
  .word 0x11110000+(\mode<<8)+13, 0x11110000+(\mode<<8)+14
  .word 0x11110000+(\mode<<8)+14, store_pc_\mode+12
.endm

@ ---- a load of the user registers in the mode `mode`; 21 words at `at`
@ user before: r1 to r14 = 0x4444xx01 to 0E; the mode: r13, r14 = 0x5555xx0D, 0E;
@ FIQ also r8 to r12 = 0x6666xx08 to 0C; loaded: 0x7777xx01 to 0E.
@ Then r1 to r14 as the mode sees them, and r8 to r14 as system mode sees them.
.macro load_test mode at
  msr cpsr_c,#SYS
  fill_low 0x44440000+(\mode<<8)
  ldr sp,=0x44440000+(\mode<<8)+13
  ldr lr,=0x44440000+(\mode<<8)+14
  msr cpsr_c,#\mode
  ldr sp,=0x55550000+(\mode<<8)+13
  ldr lr,=0x55550000+(\mode<<8)+14
  .if \mode == FIQ
  fill_high 0x66660000+(\mode<<8)
  .endif
  ldr r0,=load_values_\mode
  ldmia r0,{r1-r14}^
  nop
  ldr r0,=\at
  stmia r0,{r1-r14}
  msr cpsr_c,#SYS
  add r0,r0,#56
  stmia r0,{r8-r14}
.endm

.macro load_values mode
load_values_\mode:
  words_1_7 0x77770000+(\mode<<8)
  words_8_12 0x77770000+(\mode<<8)
  .word 0x77770000+(\mode<<8)+13, 0x77770000+(\mode<<8)+14
.endm

.macro load_expected mode
  words_1_7 0x77770000+(\mode<<8)
  .if \mode == FIQ
  words_8_12 0x66660000+(\mode<<8)
  .else
  words_8_12 0x77770000+(\mode<<8)
  .endif
  .word 0x55550000+(\mode<<8)+13, 0x55550000+(\mode<<8)+14
  words_8_12 0x77770000+(\mode<<8)
  .word 0x77770000+(\mode<<8)+13, 0x77770000+(\mode<<8)+14
.endm

.equ STORE_WORDS, 17
.equ LOAD_WORDS, 21
.equ AT_STORE, OBSERVED
.equ AT_LOAD,  OBSERVED + 5*STORE_WORDS*4
.equ AT_SYS,   AT_LOAD + 5*LOAD_WORDS*4
.equ AT_BASE,  AT_SYS + (15 + 14)*4
.equ AT_A,     AT_BASE
.equ AT_B,     AT_A + 4*4
.equ AT_C,     AT_B + 3*4
.equ AT_D,     AT_C + 4*4
.equ AT_E,     AT_D + 4*4
.equ AT_F,     AT_E + 4*4
.equ AT_G,     AT_F + 3*4
.equ AT_H,     AT_G + 3*4
.equ WORDS,    5*STORE_WORDS + 5*LOAD_WORDS + 15 + 14 + 29

start:
  store_test IRQ, AT_STORE
  store_test SVC, AT_STORE+1*STORE_WORDS*4
  store_test ABT, AT_STORE+2*STORE_WORDS*4
  store_test UND, AT_STORE+3*STORE_WORDS*4
  store_test FIQ, AT_STORE+4*STORE_WORDS*4
  b 1f
.pool
1:
  load_test IRQ, AT_LOAD
  load_test SVC, AT_LOAD+1*LOAD_WORDS*4
  load_test ABT, AT_LOAD+2*LOAD_WORDS*4
  b 1f
.pool
1:
  load_test UND, AT_LOAD+3*LOAD_WORDS*4
  load_test FIQ, AT_LOAD+4*LOAD_WORDS*4

  @ In system mode the S bit changes nothing: the registers are the user's.
  msr cpsr_c,#SYS
  fill_low 0x12340000
  ldr sp,=0x1234000D
  ldr lr,=0x1234000E
  ldr r0,=AT_SYS
  stmia r0,{r0-r14}^
  nop
  ldr r0,=load_values_sys
  ldmia r0,{r1-r14}^
  nop
  ldr r0,=AT_SYS+60
  stmia r0,{r1-r14}
  b 1f
.pool
1:

  @ ---- the base register in the list
  @ A: no writeback, base second: stored as it is
  ldr r0,=0xAAAA0000
  ldr r2,=0xAAAA0002
  ldr r1,=AT_A
  ldr r3,=AT_A+12
  stmia r1,{r0-r2}
  str r1,[r3]
  @ B: writeback, base first: stored as it was
  ldr r2,=0xBBBB0002
  ldr r1,=AT_B
  ldr r3,=AT_B+8
  stmia r1!,{r1,r2}
  str r1,[r3]
  @ C: writeback, base second: stored as it will be written back
  ldr r0,=0xCCCC0000
  ldr r2,=0xCCCC0002
  ldr r1,=AT_C
  ldr r3,=AT_C+12
  stmia r1!,{r0-r2}
  str r1,[r3]
  @ D: the same downwards
  ldr r0,=0xDDDD0000
  ldr r2,=0xDDDD0002
  ldr r1,=AT_D+12
  ldr r3,=AT_D+12
  stmdb r1!,{r0-r2}
  str r1,[r3]
  @ E: downwards without writeback
  ldr r0,=0xEEEE0000
  ldr r2,=0xEEEE0002
  ldr r1,=AT_E+12
  ldr r3,=AT_E+12
  stmdb r1,{r0-r2}
  str r1,[r3]
  @ F: a load that loads the base
  ldr r1,=base_values
  ldr r3,=AT_F
  ldmia r1!,{r0-r2}
  stmia r3,{r0-r2}
  @ G: a store of user registers with the stack pointer of the mode as base
  ldr r12,=0x1010000C
  ldr sp,=0x1010000D
  ldr lr,=0x1010000E
  msr cpsr_c,#IRQ
  ldr sp,=AT_G
  ldr lr,=0x2020000E
  stmia sp,{r12,sp,lr}^
  nop
  @ H: a load of user registers with the stack pointer of the mode as base
  ldr sp,=base_values_user
  ldmia sp,{sp,lr}^
  nop
  ldr r0,=AT_H
  stmia r0,{sp,lr}
  msr cpsr_c,#SYS
  add r0,r0,#8
  stmia r0,{sp,lr}

  ldr r0,=REPORT
  ldr r1,=expected
  ldr r2,=OBSERVED
  ldr r3,=WORDS
  ldr r4,=MARK
  stmia r0,{r1-r4}
2: b 2b
.pool

load_values IRQ
load_values SVC
load_values ABT
load_values UND
load_values FIQ
load_values_sys:
  words_1_7 0x56780000
  words_8_12 0x56780000
  .word 0x5678000D, 0x5678000E

base_values:
  .word 0xFFFF0000, 0xFFFF0001, 0xFFFF0002
base_values_user:
  .word 0x3030000D, 0x3030000E

expected:
  store_expected IRQ, AT_STORE
  store_expected SVC, AT_STORE+1*STORE_WORDS*4
  store_expected ABT, AT_STORE+2*STORE_WORDS*4
  store_expected UND, AT_STORE+3*STORE_WORDS*4
  store_expected FIQ, AT_STORE+4*STORE_WORDS*4
  load_expected IRQ
  load_expected SVC
  load_expected ABT
  load_expected UND
  load_expected FIQ
  .word AT_SYS
  words_1_7 0x12340000
  words_8_12 0x12340000
  .word 0x1234000D, 0x1234000E
  words_1_7 0x56780000
  words_8_12 0x56780000
  .word 0x5678000D, 0x5678000E
  .word 0xAAAA0000, AT_A, 0xAAAA0002, AT_A
  .word AT_B, 0xBBBB0002, AT_B+8
  .word 0xCCCC0000, AT_C+12, 0xCCCC0002, AT_C+12
  .word 0xDDDD0000, AT_D, 0xDDDD0002, AT_D
  .word 0xEEEE0000, AT_E+12, 0xEEEE0002, AT_E+12
  .word 0xFFFF0000, 0xFFFF0001, 0xFFFF0002
  .word 0x1010000C, 0x1010000D, 0x1010000E
  .word base_values_user, 0x2020000E, 0x3030000D, 0x3030000E
