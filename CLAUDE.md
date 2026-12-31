# GBA Plus
Game Boy Advance core for the Analogue Pocket (openFPGA), a fork of K3V GBA. Users install the release zip on their SD card.

# Commands
- Test tools: `sudo apt-get install -y ghdl iverilog python3-pil`
- Tests: `python3 scripts/run_tests.py` (about 20 minutes; `--quick` uses short save fixtures)
- One area only: the `run.py` or `run.sh` in its folder under `tests/`; `scripts/run_tests.py` shows the arguments
- Build: push the branch. The `Build` workflow compiles with Quartus, checks the gates and uploads the package. Local: `./scripts/build.sh` (Docker)
- Seed sweep: `gh api -X POST repos/florianalber/gba-plus/actions/workflows/sweep.yml/dispatches -f ref=<branch> -f 'inputs[seeds]=[1,2,3,4]'`
- Space per module: `benchmarks/area.md` has the measurements and the experiments already made; `python3 scripts/area_by_entity.py` prints the table from a synthesis report

# Working rules
- Run long jobs (Quartus builds, seed sweeps) on GitHub Actions.
- Merge a pull request without asking once its build is green. Pull requests marked "do not merge" are measurements and stay unmerged.
- Publish a release or beta only when the owner asks for it. The `Release` workflow raises the version itself and takes its notes from the `## vX.Y.Z` section in `CHANGELOG.md`, so add that section first.
- The limit in `benchmarks/quartus-resource-budget.json` is 18,200 ALMs. Raise it only with the owner's approval.
- Never describe something as tested on a Pocket unless the owner reported that test.
- Post nothing (issues, pull requests, comments) in upstream repositories unless the owner asks.
- Use the `verify` skill before finishing a change in behaviour.

# Conventions
- Buttons and the names of shared menu entries match GBC Plus (Y fast forward, X rewind). Features may differ.
- Do not propose cheats, or menu options that were removed on purpose: FF render mode, button turbo, unlimited and 1.5x speed, color correction, frame blending.
- List options in `interact.json` use the values 0, 1, 2 in menu order, so that `defaultval` means the same as a value and as a position. Give an entry a new `id` when the meaning of its values changes; the Pocket stores settings by id.

# Pitfalls
- The FPGA is about 92 % full, so any netlist change can miss timing. Run a seed sweep before changing RTL for it. The ALM estimate of a synthesis does not predict the fit. A new seed goes into both `src/fpga/build/ap_core.qsf` and `benchmarks/quartus-resource-budget.json`.
- Quartus treats a register as constant if it is only ever set and its start value stands only in the port declaration (`output reg x = 1'b0`), and removes the logic behind it. Simulation does not show this. It removed the whole ROM copy from the first two cartridge betas. Clear such registers explicitly and look for your own signals under "Removed Registers" in `ap_core.map.rpt`.
- Quartus does not share adders between branches: `a + 4` in one branch and `a - 4` in another become two adders. Choose the operand first and add once, with early signals: a signal that arrives late (the cycles from the CPU) may have one choice between it and the adder, and late conditions decide beside the adder whether the sum is stored. `tests/trace` guards modules rewritten this way; its `README.md` says how to add one.
- A LUT RAM (`ramstyle` "MLAB") that is read without a clock must not be asked for a word in the clock after that word was written: Quartus does not check that way through the memory, and simulation gives the new word regardless. `gba_cpu` reports such a read of its memories in simulation with a note that begins with `gba_cpu:`, and `tests/trace` and `tests/boot` fail on it.
- A bridge read returns the word latched at the previous `bridge_rd`. Data sources must latch on `bridge_rd`.
- Do not judge cartridge support by simulation alone: EEPROM saves passed there and failed on the Pocket.
