@ Test program for tb_state_roundtrip: start-up, interrupt handler and the routines that
@ leave values in the registers of the other CPU modes.
.section .start,"ax"
.arm
.global _start
_start:
  b start

@ The bench parks the CPU here (0x08000004) with made-up register contents.
.global idle_loop
idle_loop:
  b idle_loop

start:
  ldr r0,=iwl
  ldr r1,=iws
  ldr r2,=iwe
1: cmp r1,r2
  ldrlo r3,[r0],#4
  strlo r3,[r1],#4
  blo 1b
  ldr r0,=main
  orr r0,r0,#1
  bx r0
.pool

@ Called by the BIOS in IRQ mode; it has saved r0-r3, r12 and lr.
.global irq_handler
.type irq_handler,%function
irq_handler:
  mov r3,#0x04000000
  add r3,r3,#0x200
  ldrh r1,[r3,#2]            @ IF
  strh r1,[r3,#2]            @ acknowledge
  ldr r2,=irq_count
  ldr r0,[r2]
  add r0,r0,r1,lsl #4
  add r0,r0,#1
  str r0,[r2]
  tst r1,#0x10               @ timer 1
  bxeq lr
  ldr r2,=0x0203FF0C         @ MARK2 counts the timer 1 interrupts, written in IRQ mode
  ldr r0,[r2]
  add r0,r0,#1
  str r0,[r2]
  b 2f                       @ a state requested on this mark is taken at this jump
2: bx lr
.pool

@ u32 fiq_swap(u32 seed): leaves seed-dependent values in r8-r14 of FIQ mode and
@ returns a mix of what the last call left there.
.global fiq_swap
.type fiq_swap,%function
fiq_swap:
  mrs r1,cpsr
  bic r2,r1,#0x1F
  orr r2,r2,#0x11
  msr cpsr_c,r2
  eor r3,r8,r9
  add r3,r3,r10
  eor r3,r3,r11
  add r3,r3,r12
  eor r3,r3,r13
  add r3,r3,r14
  add r8,r0,#1
  add r9,r0,r0,lsl #3
  eor r10,r0,#0x55
  rsb r11,r0,#0
  add r12,r0,r0,ror #7
  eor r13,r0,r0,lsl #11
  add r14,r3,r0
  msr cpsr_c,r1
  mov r0,r3
  bx lr

@ u32 mode_mix(u32 seed, u32 mode): the same for r13, r14 and SPSR of abort (0x17)
@ or undefined (0x1B) mode.
.global mode_mix
.type mode_mix,%function
mode_mix:
  mrs r2,cpsr
  bic r3,r2,#0x1F
  orr r3,r3,r1
  msr cpsr_c,r3
  mrs r3,spsr
  eor r3,r3,r13
  add r3,r3,r14
  eor r13,r0,r0,lsl #5
  add r14,r0,#0x9E
  msr spsr_cxsf,r0
  msr cpsr_c,r2
  mov r0,r3
  bx lr

.thumb
.global svc_div
.thumb_func
svc_div:                     @ BIOS Div: supervisor mode
  swi 6
  bx lr
.global halt_cpu
.thumb_func
halt_cpu:                    @ BIOS Halt: until the next interrupt
  swi 2
  bx lr
