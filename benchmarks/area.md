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
| `gba_timer` | 638 LUTs | Each timer adds up to several cycles per step with its own adder and compare. | Medium: timer accuracy shows in music and game speed. |
| Shift registers in RAM | 150 registers | Tried in synthesis with `AUTO_SHIFT_REGISTER_RECOGNITION AUTO` as an instance assignment for `video_adapter` and `gba_gpu_drawer` only: two pipelines move into RAM, 150 registers fewer, the estimate rises by 26 ALMs. Not fitted. | Low gain for 2 M10K blocks and a change in the picture pipelines. |
| `data_unloader` | 159 LUTs, 519 registers | It only serves the 16 bytes of the `.rtc` file now, through two FIFOs kept in registers. | High: `quartus-resource-budget.json` records that these queues went back to registers on purpose, and the path can only be proven on a Pocket. |
| `gba_sound_ch3` wave RAM | 515 registers | 2 × 32 samples of 4 bits sit in flip flops; a small RAM would do. | Medium. |
| Rest of the savestate copies | 136 registers | Same change as PR 43 for the smaller registers (GPU position, sound, GPIO). | Low, small gain. |
| `save_snapshot` | 506 LUTs | Two CRC32 units; one could serve both checks in turn. | Medium: guards cartridge saves. |
| `screen_overlay` | about 80 LUTs | A divider and a modulo for the layout; constants or a counter would do. | Low. |
| CPU registers of the other modes | 864 registers plus multiplexers | Keep the banked registers in RAM. | High: every mode switch changes. |
