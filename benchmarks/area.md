# Where the FPGA space goes

Measurements of the logic the core takes, the experiments made to shrink it and
what they showed. Add new measurements here, with the commit they were taken at,
so that nobody has to take them twice.

Device: Cyclone V 5CEBA4F23C8 with 18,480 ALMs, 308 M10K blocks and 66 DSP
blocks. Tool: Quartus Prime Lite 21.1.1. The gate in
`quartus-resource-budget.json` allows 18,200 ALMs and 281 M10K blocks.

## How to measure

**Fit (the number that counts).** Only a fit says how many ALMs a change takes
and whether timing still closes. Run it on GitHub Actions:

```
gh api -X POST repos/florianalber/gba-plus/actions/workflows/sweep.yml/dispatches \
  -f ref=<branch> -f 'inputs[seeds]=[10,12,1,2,3,4]' \
  -f 'inputs[configs]=[{"name":"base","overrides":""},{"name":"area","overrides":"OPTIMIZATION_TECHNIQUE=AREA"}]'
```

Each job prints ALMs, logic cells, the slack of every clock and the SDRAM
margins. A sweep job is green even when timing fails, so read the slack.
`overrides` replaces settings of `ap_core.qsf` for that job only.

**Synthesis (quick, to see where the logic is).** Takes about five minutes and
needs Docker:

```
docker run --rm -v "$PWD:/build" -w /build/src/fpga/build \
  raetro/quartus@sha256:817a783727492269d33aa98c903e8efc216e95d785ee76bfc8f426eddee98d0b \
  bash -c "quartus_sh -t ../apf/build_id_gen.tcl && quartus_map gba_pocket -c ap_core --parallel=2"
python3 scripts/area_by_entity.py
```

`area_by_entity.py` prints LUTs and registers of every module from
`ap_core.map.rpt`. The same report lists under "Registers Removed During
Synthesis" what Quartus dropped or merged.

**The estimate of the synthesis does not predict the fit.** The device is 98 %
full. `quartus_map` prints "Estimate of Logic utilization (ALMs needed)", which
was 17,419 for v0.5.0 while the fit needed 18,139. Fewer LUTs alone did not
lower the fitted number (see "Area synthesis" below). Fewer registers did, and
by more than the estimate said: PR 43 was estimated at −431 ALMs and fitted
with −598.

## v0.5.0 (commit 10bd30a)

Fit with seed 10: **18,139 ALMs** (17,955 placed), 37,766 logic cells, 250 M10K
blocks, 30 DSP blocks. Of the placed ALMs, 7,265 hold a LUT and a register,
7,372 only LUTs and 3,279 only registers. Worst setup slack +0.208 ns, worst
hold slack +0.119 ns (both `sys_pll`).

Synthesis: 25,187 LUTs, 21,320 registers. LUTs and registers per module, with
everything below it and, in brackets, the module alone:

| Module | LUTs | Registers |
|---|---|---|
| whole core | 25,187 | 21,320 |
| `gba_top` (the GBA) | 20,751 (1,992) | 16,212 (150) |
| `gba_cpu` | 5,742 | 4,913 (3,429) |
| `gba_gpu` | 5,499 | 5,384 |
| – `gba_drawer_obj` | 2,010 | 1,487 |
| – `gba_gpu_drawer` alone | 1,025 | 1,019 |
| – `gba_drawer_merge` | 341 | 685 |
| – `gba_drawer_mode0` (four) | about 215 each | about 202 each |
| – `gba_drawer_mode2` (two) | about 313 each | about 281 each |
| – `gba_drawer_mode345` | 314 | 193 |
| – `gba_gpu_timing` | 136 | 85 |
| `gba_dma` (four channels) | 1,989 | 1,511 |
| `gba_memorymux` | 1,670 | 982 |
| `gba_sound` | 1,448 | 1,536 |
| – `gba_sound_ch3` | 315 | 515 |
| `gba_gpioRTCSolarGyro` | 1,022 | 492 |
| – `gba_rtc_clock` | 737 | 334 |
| `gba_timer` (four timers) | 638 | 415 |
| `gba_savestates` | 610 | 475 |
| `gba_serial` | 48 | 194 |
| `video_adapter` | 787 | 317 |
| – `screen_overlay` | 548 | 146 |
| `core_top` alone | 549 | 551 |
| `save_snapshot` | 506 | 286 |
| `save_state_controller` | 314 | 484 |
| `rewind_ctrl` | 300 | 159 |
| `sdram_pocket` | 279 | 455 |
| `cart_bus` | 226 | 321 |
| `audio_filters` | 214 | 351 |
| `core_bridge_cmd` | 190 | 321 |
| `rtc_persistence` | 182 | 170 |
| `data_unloader` | 159 | 519 |
| `io_pad_controller` | 142 | 175 |
| `macro_player` | 113 | 112 |
| `cart_quirks` | 112 | 4 |

The 1,992 LUTs of `gba_top` alone are the read multiplexers of the two register
buses (`gb_bus` with 267 registers, `savestate_bus` with 72). The buses are
written as tri-states, Quartus turns them into AND-OR trees.

Seeds, same commit (run 52968732690):

| Seed | ALMs | Setup | Hold | Timing |
|---|---|---|---|---|
| 1 | 18,136 | +0.088 | +0.036 | met |
| 2 | 18,105 | +0.086 | +0.107 | met |
| 3 | 18,084 | −0.170 | +0.033 | failed |
| 4 | 18,052 | +0.063 | +0.078 | met |
| 10 | 18,139 | +0.208 | +0.119 | met |
| 12 | 18,145 | +0.190 | +0.118 | met |

## Experiments

### Savestate registers without a second copy (PR 43)

Every bit of a savestate had a second register: a load wrote that one and the
reset pulse copied it into the live register (2,076 flip flops on
`savestate_bus`). For the CPU registers of all modes, the DMA addresses and
counters and the timers (1,940 bits) the second register is gone: they are
written while `gba_savestates` holds the reset, see `eProcRegLoad_gba` in
`proc_bus_gba.vhd`. The other 136 bits keep theirs.

Synthesis, 10bd30a against db5f120:

| | before | after |
|---|---|---|
| registers | 21,320 | 19,411 |
| LUTs | 25,187 | 25,204 |
| estimate, ALMs | 17,419 | 16,988 |
| `gba_cpu`, registers | 4,913 | 3,485 |
| `gba_dma`, registers | 1,511 | 1,179 |
| `gba_timer`, registers | 415 | 299 |

Fit, db5f120 (run 52977525745), 35,887 logic cells (−1,879):

| Seed | ALMs | Setup | Hold | Timing |
|---|---|---|---|---|
| 1 | 17,150 | +0.088 | +0.016 | met |
| 2 | 17,633 | +0.086 | +0.034 | met |
| 3 | 17,229 | +0.088 | +0.118 | met |
| 4 | 17,203 | −1.046 | +0.074 | failed |
| 10 | 17,541 | +0.462 | +0.050 | met |
| 12 | 17,728 | +0.127 | +0.086 | met |

Seed 10, the seed of the releases at that time: 18,139 to **17,541 ALMs** (−598). The
average of the six seeds falls from 18,110 to 17,414 (−696). Setup slack of
`sys_pll` with seed 10 rises from +0.208 to +0.637 ns (the +0.462 in the table
is the PSRAM output path), hold slack falls from +0.119 to +0.050 ns. The
SDRAM margins of seed 10 stay where they were (read setup 0.637 against 0.599,
read hold 1.318 against 1.333, write setup 2.805 against 2.764, write hold
2.503 against 2.504).

With this change synthesis merges the 16 output-enable registers of the SDRAM
data pins into one (`sdram_pocket` 455 to 440 registers). The pins carry
`FAST_OUTPUT_ENABLE_REGISTER` and the fitter gives every pin its own register
again: it reports 323 register duplicates instead of 308, and the write
margins above did not move. Check both when this area changes.

`tests/boot/tb_state_roundtrip.vhd` wrote the same four states (49,570 entries
of 64 bits each) with the core before and after the change.

The owner tested the package of this change on a Pocket: a ROM with Memories
created and loaded, rewind, Reset Core, a Memory made with v0.5.0, Play
Cartridge with a Memory, sleep and wake all worked.

### Area synthesis: no gain

`OPTIMIZATION_TECHNIQUE AREA` instead of `SPEED`, measured on 10bd30a.
Synthesis: 24,717 LUTs (−470), estimate 16,820 ALMs (−599). Fit, run
52968732690: 37,310 logic cells (−456), but the same ALMs and worse timing.

| Seed | ALMs | Setup | Hold | Timing |
|---|---|---|---|---|
| 1 | 18,130 | −0.285 | +0.095 | failed |
| 2 | 18,139 | +0.083 | +0.117 | met |
| 3 | 18,145 | +0.088 | +0.110 | met |
| 4 | 18,162 | −0.177 | +0.044 | failed |
| 10 | 18,100 | +0.097 | +0.012 | met |
| 12 | 18,161 | −0.459 | +0.008 | failed |

On average 18,140 ALMs against 18,110 with `SPEED`; three of six seeds miss
timing instead of one. `BALANCED` gives the same netlist as `SPEED` within
noise (25,216 LUTs, estimate 17,412). Not adopted.

### Shift registers in RAM: not adopted

`AUTO_SHIFT_REGISTER_RECOGNITION AUTO`, synthesis only, on 10bd30a: 20,998
registers (−322), 25,192 LUTs, 343 more RAM bits, estimate 17,298 ALMs (−121).
Quartus moves four register chains into RAM: `video_adapter|pixel_pipe`,
`gba_drawer_merge|ypos_cycle1`, `gba_gpu_drawer|pixelout_addr_1` and the clock
domain synchronizer `save_state_controller|synch_3:savestate_out`. A
synchronizer must stay in flip flops, which is why the setting is off. It could
be turned on for the three picture pipelines only; that was not fitted.

### Cartridge clock in BCD

`gba_rtc_clock` kept the calendar in binary, twice (a working copy for the time
that passed while the core was off), with three accumulators for days, hours
and minutes, and converted to and from the BCD layout of the game and the save
file. It now keeps the one calendar in BCD. One piece of logic steps it by a
second, a minute, an hour or a day; the running clock uses the second, the
catch-up all four. The outputs are held at their power-on values until the
catch-up is over, as before.

Synthesis, 13b647a against the rewrite:

| | before | after |
|---|---|---|
| `gba_rtc_clock`, LUTs | 738 | 447 |
| `gba_rtc_clock`, registers | 334 | 187 |
| all, LUTs | 25,204 | 24,861 |
| all, registers | 19,411 | 19,273 |
| estimate, ALMs | 16,988 | 16,763 |

Fit, a5f21e4 (run 52990688570), 35,484 logic cells (−403):

| Seed | ALMs | Setup | Hold | Timing |
|---|---|---|---|---|
| 1 | 16,913 | +0.088 | +0.038 | met |
| 2 | 16,979 | +0.006 | +0.085 | met |
| 3 | 16,971 | +0.087 | +0.119 | met |
| 4 | 16,922 | +0.128 | +0.011 | met |
| 10 | 16,990 | −0.008 | +0.116 | failed |
| 12 | 16,986 | +0.263 | +0.119 | met |

The average of the six seeds falls from 17,414 to 16,960 ALMs (−454), twice
what the synthesis estimated. Seed 10 misses setup by 0.008 ns on one path of
`sys_pll`, so the releases move to **seed 12**: 17,541 to **16,986 ALMs**,
setup +0.263 ns, hold +0.119 ns. SDRAM read margins of seed 12: setup 0.608,
hold 1.327.

Of the 447 LUTs, 74 only hold the outputs back during the catch-up. A first
version compared the two timestamps and subtracted them separately; taking
the borrow of the subtraction as the comparison saved 98 LUTs.

The behaviour did not change: for 5,000 random sequences of writes, resets and
ticks the old and the new module gave the same outputs in every clock, counted
from the end of the catch-up (`tests/rtc/tb_rtc_trace.vhd`; `run.py` keeps the
hashes of 24 of them). Only the catch-up takes a different number of clocks:
two per day, hour, minute and second that passed, at most 1 ms (for the 136
years that fit into the 32 bit timestamp).

The owner tried the package on a Pocket with the three steps of the pull
request (a game without clock starts, a Pokémon game shows the right time, the
clock has moved on after the core was closed for a while) and reported that it
works.

### One adder instead of several: DMA and timers

Quartus does not share an adder between branches that exclude each other.
`gba_dma_module` stepped each of its two addresses with `addr + 4`, `addr - 4`,
`addr + 2` and `addr - 2` in four branches, and synthesis built four adders of
28 bits and a multiplexer for each address, in each of the four channels. The
module now forms the step first (+4, −4, +2 or −2 as one two's complement
number) and adds once.

`gba_timer_module` had four sums for its counter and three for the prescale
counter. It now chooses what to add and has one adder for each. The prescaler
is 1, 64, 256 or 1024, so the comparison with it looks at the upper bits of the
prescale counter instead of using a comparator. How the operand is chosen
matters for the timing, see "A late signal in front of a shared adder" below.

Synthesis, each alone:

| | before | after |
|---|---|---|
| `gba_dma`, LUTs | 2,004 | 1,095 |
| estimate with the DMA change, ALMs | 16,747 | 16,241 |
| `gba_timer`, LUTs (first version) | 632 | 448 |
| `gba_timer`, registers | 299 | 291 |
| estimate with the timer change, ALMs | 16,747 | 16,643 |

No register of the two modules is removed that was not removed before (the
prescaler border of the timers is gone from the source).

The same pattern is in other modules, see the candidates below. To find it,
look for a signal that is assigned several different sums.

#### A late signal in front of a shared adder

The first version of the timer chose the operand in one chain of conditions.
The fit of the three changes (first timer version, seed 12) was green, but the
sweep showed what the chain cost:

| Seed | ALMs | Setup | Hold | Timing |
|---|---|---|---|---|
| 1 | 16,552 | +0.087 | +0.120 | met |
| 2 | 16,439 | +0.085 | +0.103 | met |
| 3 | 16,549 | +0.087 | +0.118 | met |
| 4 | 16,470 | −0.004 | +0.122 | failed |
| 10 | 16,561 | −0.003 | +0.110 | failed |
| 12 | 16,502 | +0.110 | +0.118 | met |

The average falls from 16,960 to 16,512 ALMs. But the two failures are paths
into the timers, from `vram_cycle` in seed 4 and from `new_cycles_out` of the
CPU in seed 10, both to a bit of `counter`, and in seeds 3, 4 and 10 the
tightest paths of the core inside the FPGA were timer paths. Before the change
no timer path was among the 70 tightest of any seed. The DMA paths did not
move.

The cycles reach the timers late: they come from a register of the CPU or of
`gba_memorymux` through a multiplexer in `gba_top`. With separate adders they
went straight into an adder and the conditions chose a result afterwards. In
the first version a comparison (`new_cycles >= 2`), a subtraction and the
choice of the operand stood between them and the adder.

The second version keeps one adder per counter and puts one choice in front of
it: the operand is the cycles (less 2 for a timer that waits for its start, an
early condition) or a value that is known early. The late conditions (cycles
valid, at least 2 cycles) only decide whether the sum is stored. The reload at
a start does not pass the adder. It is also smaller: `gba_timer` 441 to 380
LUTs, all 23,789 to 23,741 LUTs, estimate 16,141 to 16,059 ALMs.

A version with two adders per counter, one for the cycles alone, came to 606
LUTs for `gba_timer` and was dropped.

The sweep of the second version:

| Seed | ALMs | Setup | Hold | SDRAM read setup | Timing |
|---|---|---|---|---|---|
| 1 | 16,368 | −0.070 | +0.095 | 0.087 | failed |
| 2 | 16,431 | +0.068 | +0.103 | 0.068 | met |
| 3 | 16,416 | −0.001 | +0.116 | 0.088 | failed |
| 4 | 16,388 | +0.108 | +0.119 | 0.643 | met |
| 10 | 16,339 | +0.333 | +0.018 | 0.599 | met |
| 12 | 16,388 | −0.025 | +0.110 | 0.646 | failed |

The average is 16,388 ALMs (16,960 before the three changes). The timers are
out of the way: the tightest timer path of any seed has 0.69 ns at 85 °C, and
none is among the 20 tightest of its seed. Three seeds still fail, each by
less than 0.1 ns at 0 °C and each somewhere else: at 85 °C the tightest paths
are inside the CPU in seed 1 (`busaddress` to `prefetch_addcycles`) and seed 3
(`cpu_mode_old_fiq` to `regs`), and in seed 12 the path from `dma_switch`, the
register that puts one DMA channel on the bus, to the state of channel 3. That
path does not pass the new adders. The sweep prints the endpoints at 85 °C
only, so the failing paths at 0 °C are taken to be the same ones, not read.

Seed 12 was the build seed and fails, so the build moves to **seed 4**: 16,986
to **16,388 ALMs**, setup +0.108 ns (the output `cram0_oe_n`; the tightest
path inside the FPGA has 0.62 ns at 85 °C), hold +0.119 ns, SDRAM read setup
0.643 and read hold 1.308. Seed 10 has more setup slack but only 0.018 ns of
hold.

With every fit so far one to three of the six seeds fail, and not the same
ones: the fitter stops when timing is met, so a seed that passes says little
about the next netlist. Each change of the RTL needs its own sweep.

### Wave memory of sound channel 3 in LUT RAM

The 2 × 32 samples of 4 bits sat in 256 registers with a multiplexer over all
of them for reading. They are now a memory of 8 words of 32 bits in LUT RAM
(`ramstyle` "MLAB"; Quartus infers an `altdpram`). A word is one of the four
wave registers of a bank and is written at once; the memory is read without a
clock, so the sample arrives in the same clock as before.

Synthesis of the three changes together, 2e454c3 against the changes:

| | before | after |
|---|---|---|
| `gba_dma`, LUTs | 1,979 | 1,105 |
| `gba_timer`, LUTs | 641 | 380 |
| `gba_sound_ch3`, LUTs | 317 | 277 |
| `gba_sound_ch3`, registers | 515 | 259 |
| all, LUTs | 24,861 | 23,741 |
| all, registers | 19,273 | 19,019 |
| MLAB memory bits | 1,024 | 1,280 |
| estimate, ALMs | 16,763 | 16,059 |

The behaviour did not change. `tests/trace` has a bench for each of the three
modules that drives it with random traffic and writes every change of the
outputs, and of the internal addresses and counters, to a file. The old and the
new module gave the same file for 40 sequences of 400,000 clocks each for the
DMA (more than a million transfers) and for the timers, and for 6.3 million
clocks of channel 3. `run.py`
keeps the hashes of four sequences each, recorded with the old modules.

Versions with one deliberate error each (a wrong step, a wrong prescaler, a
swapped sample and so on) show what the benches notice: 7 of 7 in the DMA, the
one in channel 3, and 16 of 19 in the second version of the timers. One error
in the first version of the timers was only noticed after the bench was made
to repeat a start just before cycles arrive. The three that pass sit in the
branch for a timer that counts up and counts cycles at once. No timer of the
core reaches it: only timer 0 counts cycles with the count-up bit set, and its
count-up input is tied to 0. With timer 0 wired to the ticks of timer 3 for
the test, the old and the new module gave the same file for 12 sequences and
the three errors were noticed.

### One adder instead of several: CPU

`gba_cpu` is the largest module. Three changes of the same kind as in the DMA:

- **ALU.** Add, subtract and both with carry were five sums in four branches.
  They are one adder: a subtraction adds the inverted operand and one, and for
  the two with carry the carry flag takes the place of that one.
- **Address of a transfer.** `busaddress` was stepped by `+ busaddmod`,
  `- busaddmod`, `+ 4` and `- 4` in seven places. One adder with a chosen
  operand does all of them.
- **One register read for two uses.** The addend of a multiplication and the
  register that a block transfer stores each read `regs` through a multiplexer
  of their own over the 16 registers. The two never run at the same time and
  share one read.

Every operand of the two adders comes from a register and passes one choice
on its way, so the rule of "A late signal in front of a shared adder" holds.

Synthesis, one step after the other, on the tree with the first timer version:

| | all, LUTs | estimate, ALMs |
|---|---|---|
| before | 23,789 | 16,141 |
| ALU | 23,640 | 15,988 |
| ALU and address | 23,578 | 15,969 |
| ALU, address and register read | 23,475 | 15,840 |

All three on the tree of PR 45:

| | before | after |
|---|---|---|
| `gba_cpu`, LUTs | 5,805 | 5,416 |
| `gba_cpu`, registers | 3,487 | 3,485 |
| all, LUTs | 23,741 | 23,404 |
| all, registers | 19,019 | 19,018 |
| estimate, ALMs | 16,059 | 15,772 |

Synthesis now merges bits 0 and 1 of `endaddressRlist` with those of
`endaddress`, which is right: both are the base register plus a multiple of 4.
It also merges `bus_fetch_acc[1]` with `bus_fetch_acc[0]`; the two bits are
always the opposite of each other and have no start value. No other register
of the CPU is removed that was not removed before.

`tests/trace/tb_cpu_trace.vhd` runs the CPU on a memory that returns a hash of
the address, shaped so that every kind of instruction comes up often, in ARM
and Thumb, with interrupts, halts, DMA pauses, wait states, resets and loads of
the registers at random times. Every change of the outputs and of the
registers, read over the savestate bus, goes to the file. The CPU of v0.5.0
formed four sums as integers, which stops the simulator above 16#7FFFFFFF#;
they are written with signed numbers now, which gives the same sum, and the
hashes were recorded with that CPU. The old and the new CPU gave the same file
for 52 sequences of 100,000 clocks. Of 12 versions with one deliberate error
each (a wrong carry, a subtraction that adds, a wrong step or direction of the
address, the wrong register in the shared read), all were noticed, nine of
them in both of two sequences and three in one.

The sweep:

| Seed | ALMs | Setup | Hold | SDRAM read setup | Timing |
|---|---|---|---|---|---|
| 1 | 16,231 | +0.087 | +0.079 | 0.087 | met |
| 2 | 16,216 | +0.086 | +0.071 | 0.086 | met |
| 3 | 16,223 | +0.087 | +0.118 | 0.087 | met |
| 4 | 16,225 | +0.040 | +0.118 | 0.648 | met |
| 10 | 16,311 | +0.274 | +0.119 | 0.640 | met |
| 12 | 16,261 | +0.211 | +0.118 | 0.608 | met |

All six seeds meet timing, for the first time in these sweeps, and the average
falls from 16,388 to 16,245 ALMs. Seed 4, the build seed, keeps only 0.040 ns
of setup, on a path inside the SDRAM controller (`state` to `sd_addr`). The
build moves to **seed 10**, which has the most slack on both sides: 16,388 to
**16,311 ALMs**, setup +0.274 ns (the output `cram0_ub_n`), hold +0.119 ns.

Tried in the CPU and not adopted:

| Change | all, LUTs | registers | estimate, ALMs | Why not |
|---|---|---|---|---|
| One adder each for `PC + 2` / `PC + 4` and `new_pc + 2` / `new_pc + 4`, on top of the ALU | 23,640 to 23,635 | same | 15,988 to 15,970 | No gain, and the tightest paths of the CPU start at the PC. |
| One rotator for all five kinds of shift | 23,404 to 23,432 | 19,018 to 18,889 | 15,772 to 15,765 | 28 LUTs more for 129 registers fewer; compared with the old CPU for one sequence only. Worth a fit if space is needed again. |
| The 46 savestate words of the CPU read through one multiplexer by address instead of a selector for each word | 23,404 to 22,961 | 19,018 to 19,020 | 15,772 to 15,715 | 443 LUTs fewer but hardly an ALM by the estimate: the multiplexer needs wide LUTs, which do not share an ALM. Same file for 8 sequences. |

### Tile backgrounds: the offset in a tile from bits

`gba_drawer_mode0` draws the tile backgrounds and is built four times. For the
address of a pixel it added the byte in the row (`x`, `3 - x` or `7 - x` with
a flip) to the start of the tile and then the row (`y * 4` or `y * 8`, with
`7 - y` for a flip): five sums in a chain of two. The byte and the row never
share a bit, and a flip only turns the bits over. The module now puts the
offset together from these bits and adds it once.

Synthesis on the tree with the CPU change:

| | before | after |
|---|---|---|
| `gba_drawer_mode0`, LUTs, each of four | 227 to 232 | 182 to 185 |
| all, LUTs | 23,404 | 23,230 |
| all, registers | 19,018 | 19,020 |
| estimate, ALMs | 15,772 | 15,749 |

The registers of the module are the same; bits 17 and 18 of `pixeladdr_base`
were removed before as stuck at 0 and are removed now as unused.

The sweep:

| Seed | ALMs | Setup | Hold | SDRAM read setup | Timing |
|---|---|---|---|---|---|
| 1 | 16,038 | +0.087 | +0.119 | 0.087 | met |
| 2 | 16,073 | +0.086 | +0.117 | 0.086 | met |
| 3 | 16,073 | +0.088 | +0.101 | 0.088 | met |
| 4 | 16,016 | −0.739 | +0.119 | 0.645 | failed |
| 10 | 16,068 | +0.198 | +0.046 | 0.599 | met |
| 12 | 16,039 | +0.248 | +0.089 | 0.648 | met |

The average falls from 16,245 to 16,051 ALMs, eight times what the estimate of
the synthesis said. Seed 10, the build seed, passes with 0.046 ns of hold; the
build moves to **seed 12**, which has more of both: 16,311 to **16,039 ALMs**,
setup +0.248 ns (the output `cram0_lb_n`), hold +0.089 ns.

No other test draws a picture: the tests of the whole core replace the GPU,
and `tests/video` checks the video adapter. `tests/trace/tb_mode0_trace.vhd`
is the guard. It draws lines with every setting of a background, scroll
positions, mosaic, a memory and a palette that hold a hash of the address and
answer after a random delay, and settings that change in the middle of a line.
The old and the new module gave the same file for 40 sequences of 200,000
clocks (about 2,500 lines and 580,000 pixels). Six versions with one deliberate error
each were all noticed: a flip left out for 16 or for 256 colors or for the
row, a wrong shift of the row, the wrong bits of `x`, and an OR in place of
the sum. The last one only differs when the color depth changes between the
two clocks in which the address is formed, which the bench reaches.

The same idea in the sprites, one sum each for the address of a line and of a
pixel in `gba_drawer_obj`, came to 23,370 LUTs and an estimate of 15,756 ALMs
from the same start and was not adopted: 34 LUTs do not pay for a change in
the largest drawer.

### CPU: the registers of the other modes in LUT RAM

The CPU has r13, r14 and the SPSR once for each mode and r8 to r12 once more
for FIQ. `gba_cpu` kept these 27 words in registers (864 flip-flops), with
multiplexers that swap them with `regs` at a mode switch and a place on the
savestate bus for each. They are now in eight memories in LUT RAM, one for
each register number with the mode as the address: two words each for r8 to
r12, eight each for r13, r14 and the SPSR, of which six are used. A mode switch
still takes one clock: each memory writes the register of the mode that is
left and reads the one of the mode that is entered, two different words.
Quartus infers an `altdpram` of the type MLAB for each (`ramstyle` "MLAB,
no_rw_check"). A memory of 32 bits takes two MLAB blocks whatever its depth,
about 20 ALMs.

A memory has one port to read and one to write, which decides the rest:

- Reading. The CPU has the port during a mode switch and while a block
  transfer with the S bit picks a user register. At all other times the word
  that the savestate bus asked for last is read. `gba_savestates` reads the
  state only after the CPU has stood still for 100 clocks, so the two never
  meet.
- The savestate bus. Its address comes from `gba_savestates` across the chip
  and has two clocks for that (`core_constraints.sdc`). It must not stand in
  front of the memories. The first fit did that: the address was decoded and
  went straight to the read address, so a path led from it through a memory
  into `regs` and into the word that a block transfer stores, and all six
  seeds of the sweep missed setup by 1.0 to 1.8 ns (the first sweep below). Now the
  CPU takes memory and word into registers when the address has stood for two
  clocks, and only these registers go to the memories. A read therefore takes
  longer: `gba_savestates` sets the address with a read strobe, the CPU takes
  memory and word at the second clock edge after it and the word that was read
  at the third, and from then on it answers `done`, for which
  `gba_savestates` has always waited. A save takes 54 clocks longer.
  `gba_savestates` did not change.
- Writing. A mode switch, a block transfer that loads a user register, and
  the load of a state, which `gba_savestates` does while it holds the reset.
- Timing. In the Cyclone V a LUT RAM takes address and data at the rising
  edge and writes after it (Intel's handbook; older families wrote on the
  falling edge). A read without a clock of the word that was written at the
  last edge has to pass through the memory within that clock, and Quartus does
  not check that way unless told to ("MLAB Add Timing Constraints For
  Mixed-Port Feed-Through Mode Setting Don't Care" is off). The CPU never does
  it: a mode switch reads and writes in the same clock, different words, and
  from one access to the next it needs at least two clocks (the start of an
  interrupt right after an instruction that switched the mode is the shortest
  case). In the simulation `gba_cpu` reports such a read with a note.
- What the registers could do and the memories cannot, three cases that a
  program does not reach as intended; they are listed above the memories in
  `gba_cpu.vhd` and the simulation reports them: a switch from FIQ to FIQ,
  where the registers stored r8 to r12 in the bank of the other modes as well,
  over theirs, and a mode switch in the very clock in which a block transfer
  reads or writes a user register, which needs a reset in the middle of that
  transfer.

Synthesis, f220f83 against the change:

| | before | after |
|---|---|---|
| `gba_cpu`, LUTs | 5,401 | 5,300 |
| `gba_cpu`, registers | 3,486 | 2,636 |
| `gba_top` alone, LUTs (the selectors of the savestate bus) | 1,931 | 1,374 |
| all, LUTs | 23,230 | 22,587 |
| all, registers | 19,020 | 18,184 |
| MLAB memory bits | 1,280 | 2,368 |
| estimate, ALMs | 15,749 | 15,255 |

All eight memories are in the RAM summary of `ap_core.map.rpt` as MLAB, and
none of the new registers is under "Removed Registers".

The first fit (the first commit of PR 48, e3a3d18), with the address of the
savestate bus in front of the memories:

| Seed | ALMs | Setup | Hold | SDRAM read setup | Timing |
|---|---|---|---|---|---|
| 1 | 15,644 | −1.233 | +0.099 | 0.088 | failed |
| 2 | 15,653 | −1.583 | +0.119 | 0.086 | failed |
| 3 | 15,622 | −1.236 | +0.119 | 0.088 | failed |
| 4 | 15,625 | −1.225 | +0.013 | 0.639 | failed |
| 10 | 15,626 | −1.037 | +0.012 | 0.616 | failed |
| 12 | 15,604 | −1.809 | +0.060 | 0.608 | failed |

Dozens of the worst paths of seed 12 ran from `internal_bus_out.Adr` of
`gba_savestates` into `block_writevalue`, `ss_bank_q` and `regs` of the CPU,
and next to so many failing paths the multiplier and the ALU of the CPU fell
below zero as well.

The fit with the address in registers:

| Seed | ALMs | Setup | Hold | SDRAM read setup | Timing |
|---|---|---|---|---|---|
| 1 | 15,604 | +0.044 | +0.023 | 0.044 | met |
| 2 | 15,649 | +0.086 | +0.105 | 0.086 | met |
| 3 | 15,622 | +0.087 | +0.094 | 0.087 | met |
| 4 | 15,638 | +0.333 | +0.049 | 0.645 | met |
| 10 | 15,706 | +0.184 | +0.084 | 0.640 | met |
| 12 | 15,566 | +0.417 | +0.113 | 0.646 | met |

All six seeds meet timing. The average falls from 16,051 to 15,631 ALMs, 420
fewer, where the synthesis estimated 494. The build stays on **seed 12**:
16,039 to **15,566 ALMs**, setup +0.248 to +0.417 ns, hold +0.089 to
+0.113 ns. In the fit of seed 12 `gba_cpu` needs 3,953 ALMs (4,142 before) and
`gba_top` alone 838 (1,167 before), and each memory 20.

No path from the savestate bus is among the 70 tightest of any seed. The
paths that are new there lead through a memory, most of them from the control
of the CPU to `ss_bank_q`, the register that holds the word for the savestate
bus: the tightest has 0.634 ns (seed 3). That register is only looked at while
the CPU stands still, but it is timed like any other.

The bench `tb_cpu_trace` read these words over the savestate bus while the CPU
ran, which the memories do not allow. It now reads them as `gba_savestates`
does: it waits for a jump, stops the steps, waits until the bus is quiet and
reads the whole state. It sets each address with a read strobe and takes the
word at the first clock edge at which `done` is high, and it gives every word
six clocks, so that the old CPU, which answers at once, and the new one give
the same file. The old CPU gave the old hashes with the old bench, and the new
hashes in `run.py` were recorded with the old CPU and the new bench.

The old and the new CPU gave the same file for 45 of 46 sequences of 100,000
clocks each (474,000 instruction fetches, 65,000 jumps, 1,515 reads of the
whole state), and the CPU reported nothing in them. The 46th reaches a switch
from FIQ to FIQ, which the CPU reports. There the old CPU copied r8 to r12
into the bank of the other modes as well and so overwrote theirs; the new one
leaves them alone. The old CPU without that one store gives the same file as
the new one for this sequence. `run.py` keeps the hashes of six of the other
sequences.

For the state of the whole core, `tests/boot/tb_state_roundtrip.vhd` with the
generic `DUMP` writes the four states it takes to files. The files of the old
and the new CPU are the same bit for bit, at 1x and at 3x. This test reads and
loads the states with `gba_savestates` itself.

34 versions with one deliberate error each went through the bench: a wrong
word for a mode, the old mode read or the new one written, r14 or the SPSR
loaded over what an interrupt has just saved, a transfer that reads or loads
the wrong bank, a wrong place in the table for the savestate, a write of the
savestate one clock off, a read that answers `done` too early or takes its
word too early, and so on. All were noticed, 20 of them by the first sequence
tried and the rest by the fourth at the latest. One of them loads the SPSR of
bank 0 when user mode is entered. It shows only in that register and for one
clock: in user mode the CPU copies the CPSR into it in every clock, and
nothing reads it in that clock.

## What features cost

### Link cable, cartridge save backup, CPU turbo, sensors

Four features added together on top of the CPU with its registers in LUT RAM
(commit d601552). Synthesis:

| | before | after |
|---|---|---|
| all, LUTs | 22,587 | 24,071 |
| all, registers | 18,184 | 18,990 |
| estimate, ALMs | 15,255 | 16,181 |

By module, LUTs / registers:

| Module | before | after | for |
|---|---|---|---|
| `gba_serial` | 52 / 194 | 660 / 540 | link cable: K3V GBA's multi-player mode for two |
| `cart_save_import` | none | 232 / 219 | backup: reads SRAM, Flash or EEPROM before the game starts |
| `cart_backup` | none | 230 / 77 | backup: file names, open and write commands |
| `core_bridge_cmd` | 191 / 321 | 248 / 331 | backup: the two commands to the Pocket |
| `cart_bus` | 230 / 321 | 239 / 321 | backup: a second client |
| `gba_gpioRTCSolarGyro` | 717 / 345 | 791 / 383 | solar sensor and gyro |
| `gba_memorymux` | 1,703 / 982 | 1,747 / 998 | tilt sensor |
| `core_top` alone | 546 / 551 | 704 / 616 | settings, the hold while a link is up, the sensors on buttons, the order and the watchdog of the backup |
| `gba_top` alone | 1,374 / 150 | 1,447 / 151 | CPU turbo and the ports of the others |

The link cable is the largest part: 608 LUTs and 346 registers. Of
`cart_save_import`, 64 LUTs and 60 registers are the check for a RAM behind a
ROM that names a Flash. CPU turbo is a handful of gates: the pacer gives the
cycle to timers, picture and sound instead of the CPU. The other modules move
by what one synthesis differs from the next (`gba_gpu` −32 LUTs with no
change in it).

No register of the new parts is removed as stuck; the report lists only
merged ones (bits that always hold the same value), the unused bits of the
file name (`bridge_rd_data[7,15,23,31]` of `cart_backup`, always 0 in ASCII
and in the four file sizes) and what K3V's link module leaves unused in
normal serial mode.

The sweep:

| Seed | ALMs | Setup | Hold | SDRAM read setup | Timing |
|---|---|---|---|---|---|
| 1 | 16,826 | +0.087 | +0.119 | 0.094 | met |
| 2 | 16,859 | +0.085 | +0.067 | 0.093 | met |
| 3 | 16,801 | +0.044 | +0.109 | 0.054 | met |
| 4 | 16,868 | +0.162 | +0.062 | 0.643 | met |
| 10 | 16,740 | +0.235 | +0.093 | 0.637 | met |
| 12 | 16,809 | +0.246 | +0.098 | 0.608 | met |

All six seeds meet timing. The average rises from 15,631 to 16,817 ALMs,
1,186 more, where the synthesis estimated 926. The build stays on **seed 12**:
15,566 to **16,809 ALMs**, setup +0.417 to +0.246 ns (the output
`cram0_oe_n`), hold +0.113 to +0.098 ns. That leaves 1,391 ALMs to the limit
of 18,200; the older target of 16,500 in `quartus-resource-budget.json` is
passed by 309.

In the fit of seed 12 (column "ALMs needed") `gba_serial` takes 436 ALMs, 64
before, `cart_save_import` 137, `cart_backup` 124 and `core_bridge_cmd` 165,
127 before.

The tightest paths inside the core moved. In seed 12 they now start at the
latched bus address of `gba_memorymux` (`adr_save`) and end in the state of
that module, with 0.397 ns, and in the data it writes to the registers, with
0.572; on main none of the 70 tightest paths of this seed started there, they
were in the CPU. Seed 3 has such paths too (0.351 ns, into the address decode
of a GPU register), seed 1 has one with 0.919, seeds 2, 4 and 10 have none
among their 70 tightest.
`gba_memorymux.vhd` itself did not change; its tilt sensor, which compares
the whole address, was removed as constant before and is live now. Whether
that is the cause was not measured.

### CPU: block transfers corrected

Not a change for space: two corrections to STM and LDM in `gba_cpu` (the
registers of user mode with the S bit, and the base register in the list
without writeback; `tests/cpu` has the test). They add no register and change
a few conditions, but every change to the netlist gives a new fit:

| Seed | ALMs | Setup | Hold | SDRAM read setup | Timing |
|---|---|---|---|---|---|
| 1 | 16,850 | +0.088 | +0.105 | 0.088 | met |
| 2 | 16,898 | +0.085 | +0.119 | 0.085 | met |
| 3 | 16,919 | +0.088 | +0.027 | 0.088 | met |
| 4 | 16,928 | +0.378 | +0.105 | 0.641 | met |
| 10 | 16,921 | +0.353 | +0.116 | 0.633 | met |
| 12 | 16,715 | -0.254 | +0.100 | 0.646 | failed |

Seed 12, the build seed, misses setup by 0.254 ns in `sys_pll` at the slow
corner at 0 °C, in the build and in the sweep alike. The build moves to
**seed 4**: 16,809 to **16,928 ALMs**, setup +0.246 to +0.378 ns, hold +0.098
to +0.105 ns. The average of the six is 16,872 ALMs (16,817 before).

### Screen formats, time display, rumble

Three features added together on top of the four above. All figures down to
the sweep were measured on main e200136, before the CPU correction above was
merged. Synthesis:

| | before | after |
|---|---|---|
| all, LUTs | 24,071 | 24,569 |
| all, registers | 18,990 | 19,300 |
| estimate, ALMs | 16,181 | 16,417 |

By module, LUTs / registers:

| Module | before | after | for |
|---|---|---|---|
| `play_clock` | none | 303 / 180 | time display: a second from 74.25 MHz, the time of day, session and total time in decimal digits, the 16 byte record of the total with its check, the choice of the text |
| `screen_overlay` | 548 / 146 | 594 / 178 | time display: up to six small characters and the darker box behind them |
| `rumble_pak` | none | 73 / 39 | rumble: the 2.54 ms of the Rumble Pak and the two writes to the slot |
| `gba_gpioRTCSolarGyro` | 791 / 383 | 795 / 384 | rumble: the motor line on GPIO 3 |
| `core_bridge_cmd` | 248 / 331 | 253 / 334 | the Dock notice (0x00B2) and "the slot has power" from 0x00B1 |
| `video_adapter` without the overlay | 239 / 171 | 242 / 171 | screen formats: the slot command in the blanking |
| `core_top` alone | 704 / 616 | 811 / 625 | three settings, the choice of the scaler slot, the slot pins shared with the rumble driver, a third size word for the Pocket, one more source on the bridge's read bus |

The screen formats are nearly free: the Pocket's scaler does the work, the
core only names one of four entries of `video.json`. The time display is the
large part, 349 LUTs and 212 registers in its two modules. The figures for
`screen_overlay` and `video_adapter` "before" are those of v0.5.0; the two
files did not change in between.

Removed registers: of the new parts only bits that cannot change
(`scaler_slot[2]`, four slots need two bits; the address and data bits
`rumble_pak` never sets) and merged ones (`bridge_rd_data[7,15,29,31]` and `[28,30]` of
`play_clock`, equal to each other in all four words; `gba_running` in `core_top` is
the same signal as `gbaon` in `gba_top`).

The sweep (e200136 with the three features, without the CPU correction):

| Seed | ALMs | Setup | Hold | SDRAM read setup | Timing |
|---|---|---|---|---|---|
| 1 | 16,889 | +0.044 | +0.117 | 0.054 | met |
| 2 | 16,865 | +0.085 | +0.097 | 0.093 | met |
| 3 | 16,874 | +0.087 | +0.076 | 0.094 | met |
| 4 | 16,862 | −0.173 | +0.118 | 0.648 | missed |
| 10 | 16,866 | −0.029 | +0.089 | 0.599 | missed |
| 12 | 16,772 | +0.147 | +0.101 | 0.629 | met |

The average rises from 16,817 to 16,855 ALMs, 38 more, where the synthesis
estimated 236: the fitter packs the fuller chip more densely. Seed 12, the
build seed of e200136, goes from 16,809 to 16,772 ALMs, setup +0.246 to
+0.147 ns, hold +0.098 to +0.101 ns, 250 M10K as before.

Four of six seeds meet timing, where all six did before. Seeds 4 and 10 miss
it at the same two outputs and nowhere else: `cram0_lb_n` (−0.173 and −0.029
ns) and `cram0_oe_n` (−0.155 and −0.007 ns), from their registers in
`psram_cram0` to the pins. These are the tightest paths of seed 12 as well
(+0.147 and +0.196 ns) and were before this change (+0.246 at `cram0_oe_n`);
in seeds 1, 2 and 3 the same outputs have +0.775 to +1.066 ns. Nothing in
this change touches that memory. How far the fitter puts these two registers
from their pins decides whether a seed passes; they have no assignment that
keeps them at the pin. Inside the core the tightest path of seed 12 has
+0.513 ns.

Together with the CPU correction above (main 62b4945 merged in, the state
that went to main), fitted again:

| Seed | ALMs | Setup | Hold | SDRAM read setup | Timing |
|---|---|---|---|---|---|
| 1 | 16,857 | +0.087 | +0.119 | 0.087 | met |
| 2 | 16,822 | +0.085 | +0.119 | 0.085 | met |
| 3 | 16,898 | +0.069 | +0.118 | 0.069 | met |
| 4 | 16,859 | +0.304 | +0.106 | 0.643 | met |
| 10 | 16,839 | +0.407 | +0.014 | 0.599 | met |
| 12 | 16,879 | +0.322 | +0.112 | 0.608 | met |

All six seeds meet timing, seeds 4 and 10 included, which missed it without
the CPU correction, and seed 12, which missed it with the CPU correction
alone. The three results do not rank the seeds: each change to the netlist
gives every seed a new placement, and a seed that passed one netlist says
nothing about the next. The build stays on **seed 4**, the seed of main:
16,928 to **16,859 ALMs**, setup +0.378 to +0.304 ns, hold +0.105 to
+0.106 ns, 250 M10K. The average of the six is 16,859 ALMs (16,872 with the
CPU correction alone), so the three features cost nothing that the fit can
show. That leaves 1,341 ALMs to the limit of 18,200. The tightest path of
seed 4 is again `cram0_lb_n` (+0.304 ns); inside the core it has +0.529 ns.
The hold of seed 10 (+0.014 ns) is the smallest margin of the six.

## Other cores

- **MiSTer GBA and mincer_ray's GBA core 2.0.0** keep the same second register
  for every savestate bit, so there was nothing to copy for PR 43.
- **mincer_ray 2.0.0** (MiSTer's accuracy branch, GBA on its real 16.78 MHz
  clock), synthesis with the same Quartus, LUTs ours / theirs: CPU 5,735 /
  4,759, GPU 5,571 / 4,685, memory 1,644 / 2,951, DMA 1,988 / 2,035, sound
  1,450 / 1,469, timers 620 / 302, savestates 563 / 758. Their core runs the GBA
  at one cycle per clock and needs less logic to count cycles; taking a module
  from it means rebuilding the core on that base.

## Candidates that were not tried

Estimates from reading the code and the table above, not measured.

| Candidate | Size today | Idea | Risk |
|---|---|---|---|
| Sound: cycle counters | adders of 17 to 24 bits | `soundcycles_*` in the four channels count up and subtract a constant in separate sums. | Low, small gain. |
| Shift registers in RAM | 150 registers | Tried in synthesis with `AUTO_SHIFT_REGISTER_RECOGNITION AUTO` as an instance assignment for `video_adapter` and `gba_gpu_drawer` only: two pipelines move into RAM, 150 registers fewer, the estimate rises by 26 ALMs. Not fitted. | Low gain for 2 M10K blocks and a change in the picture pipelines. |
| `data_unloader` | 159 LUTs, 519 registers | It only serves the 16 bytes of the `.rtc` file now, through two FIFOs kept in registers. | High: `quartus-resource-budget.json` records that these queues went back to registers on purpose, and the path can only be proven on a Pocket. |
| Reading the savestate words | 1,460 LUTs, 84 registers | Measured, not estimated: with the read data of `gba_savestates` tied to 0, synthesis of the tree with the three changes above goes from 23,741 to 22,281 LUTs and the estimate from 16,059 to 15,201 ALMs. About 67 words of 32 bits from all modules share one bus, and each module puts its words on it with a selector of its own. A multiplexer by address for the words of the CPU was tried and hardly saves an ALM (see the CPU above). Untried: reading through a read port that a module already has, or handing the words out one after the other. | Medium: Memories and rewind read every word; the trace benches and `tests/boot` compare them. |
| Rest of the savestate copies | 136 registers | Same change as PR 43 for the smaller registers (GPU position, sound, GPIO). | Low, small gain. |
| `save_snapshot` | 506 LUTs | Two CRC32 units; one could serve both checks in turn. | Medium: guards cartridge saves. |
| `screen_overlay` | about 80 LUTs | A divider and a modulo for the layout; constants or a counter would do. | Low. |
