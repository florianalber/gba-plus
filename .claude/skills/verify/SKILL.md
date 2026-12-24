---
name: verify
description: "Checks changes to GBA Plus with the regressions, the Quartus build and a test package, and tries to break them. Use before finishing any change in behaviour, not for changes to documentation or tests only."
user-invocable: true
---

The core cannot run here. Simulation and the build are checked here, the Pocket only by the owner. Never publish a release or beta to test something.

1. Run the tests of the changed area under `tests/`, then `python3 scripts/run_tests.py`. The full run takes about 17 minutes: start it in the background or let the `regressions` job do it.
2. Try to break the change in simulation: reset or rewind in the middle of an access, fast forward and 0.5x, a save that is still being written, a loaded Memory, a cartridge instead of a ROM file. Add a test that fails without the change.
3. Push the branch and wait for the `Build` workflow. It checks timing, the ALM and M10K budget and the regressions. If only timing fails, run the `Sweep` workflow before changing RTL.
4. For new registers, look under "Removed Registers" in `ap_core.map.rpt`. The CI artifacts do not contain this file; it needs a local synthesis with Quartus (Docker image in `scripts/build.sh`). If that is not possible, say that it is unchecked.
5. Core flow that must always work: a ROM starts, its save loads and is written, Memories load, fast forward and rewind work, Play Cartridge starts. Name the steps of it that the change could affect.
6. Report what ran and what it showed (ALMs, setup and hold slack, seed), the link to the package, short test steps for the Pocket, and what is untested. On a failure, quote the error.
