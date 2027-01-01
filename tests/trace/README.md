# Trace tests

These tests guard modules that were rewritten to save space. A rewrite of this kind must not
change what the module does, down to the clock.

Each bench drives one module with random but repeatable traffic (the generic `SEED` selects
the sequence) and writes every change of its outputs to a file. Where the module has internal
state that the outputs show late or not at all, the bench also reads it over the savestate bus.
`run.py` compares the hash of each file with the one recorded from the module before the
rewrite.

| Bench | Module | What the rewrite changed |
|---|---|---|
| `tb_sound_ch3.vhd` | `gba_sound_ch3` | wave memory in a small RAM instead of registers |
| `tb_dma_trace.vhd` | `gba_dma` with its four `gba_dma_module` | one adder for each address instead of four |
| `tb_timer_trace.vhd` | `gba_timer` with its four `gba_timer_module` | one adder for each counter |
| `tb_cpu_trace.vhd` | `gba_cpu` | one adder in the ALU, one for the address of a transfer, one register read for two uses; the registers of the other modes in eight small memories instead of 27 registers |
| `tb_mode0_trace.vhd` | `gba_drawer_mode0` | the offset of a pixel in its tile put together from bits and added once |

Run them with `python3 tests/trace/run.py`. They take about two minutes on four cores.

The CPU bench has no program of its own: the memory returns a hash of the address, shaped so
that every kind of instruction comes up often, and the CPU runs whatever it finds, in ARM and
Thumb, through interrupts, halts, resets and loads of its registers.

The registers of the other modes (r13, r14 and SPSR of each mode, r8 to r12 of FIQ) are in
memories, which the savestate bus can read only while the CPU does not, and which answer some
clocks after the address. So the bench reads them the way `gba_savestates` does: now and then
it waits for a jump, stops the steps, waits until the bus is quiet and reads the whole state.
It sets each address with a read strobe, leaves out the first clock edge after it and takes
the word at the first edge at which `done` is high. Every word gets six clocks, so that a CPU
that answers at once and one that answers later give the same file; a word without an answer
is written as such. A bench that has to change like this needs new hashes: record them with
the new bench and the module as it was, after that module has given the old hashes with the
old bench.

In the simulation `gba_cpu` reports, with a note that begins with `gba_cpu:`, the cases in
which the memories cannot do what the registers did (they are listed above the memories in
`gba_cpu.vhd`), a word that is read in the clock after it was written, which Quartus does
not check, and a read over the savestate bus while the CPU reads the memories itself.
`run.py` fails if such a note appears.

## Rewriting another module

1. Write a bench like these for the module as it is. Make it reach the rare cases often: the
   benches here end with an assertion that enough happened (transfers, overflows, sound).
2. Add it to `BENCHES` in `run.py` and record its hashes with `python3 tests/trace/run.py --record`.
3. Rewrite the module. The hashes must stay the same.
4. Put a few wrong versions of the rewrite through the bench, each with one deliberate error.
   If a wrong version passes, the bench does not reach that case yet.

A change that is meant to alter the behaviour needs new hashes. Record them only after the
change has been checked by other means, and say so in the commit.

The hashes of the CPU were recorded anew in this way once: for two corrections to block
transfers, which `tests/cpu` checks with a program that knows the right result. The CPU from
before the memories with the same two corrections gives the same hashes.
