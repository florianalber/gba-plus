# GBA Plus for Analogue Pocket

[![Latest Release](https://img.shields.io/github/v/release/florianalber/gba-plus?label=latest)](https://github.com/florianalber/gba-plus/releases/latest)
[![Build](https://github.com/florianalber/gba-plus/actions/workflows/build-branch.yml/badge.svg?branch=main)](https://github.com/florianalber/gba-plus/actions/workflows/build-branch.yml)
[![Platform](https://img.shields.io/badge/platform-Analogue%20Pocket-blue)](https://openfpga-library.github.io/analogue-pocket/)

GBA Plus is an open-source Game Boy Advance core for the Analogue Pocket. It is
a fork of [K3V GBA](https://github.com/K3v-68/k3v-gba) that adds:

- **Rewind** on X, about 15 seconds back.
- **Fast forward you can actually play at**: throttled to 2x by default instead
  of running as fast as the core can go.
- **Safer saves and memory timing**: protection against corrupted saves when
  you quit a game, and SDRAM timing that follows the datasheet.

The price for this is the **link port, which is removed**. See
[What was removed](#what-was-removed) before you install.

GBA Plus is not a ground-up GBA implementation. The CPU, GPU, audio, DMA and
timers come from the [MiSTer GBA core](https://github.com/MiSTer-devel/GBA_MiSTer),
ported to the Pocket by
[mincer-ray/openfpga-GBA](https://github.com/mincer-ray/openfpga-GBA), and
reworked by K3V (RTC, saves, bridge handshakes, test and release tooling).
Game compatibility should track those projects.

## What GBA Plus changes

Compared with K3V GBA v0.1.5:

| Change | What you get |
| --- | --- |
| Rewind | Hold X to step back through the last 15 seconds (4 snapshots per second). Selectable: 15, 31 or 62 seconds, or off. |
| Throttled fast forward | **Fast Forward Speed**: Unlimited, 1.5x, 2x (default) or 3x. |
| Phase-locked video | The output raster is locked to the GBA's frame, which removes up to one frame of random input lag. |
| Save protection on exit | Quitting a game while it is still writing its save no longer leaves a half-erased flash sector in the save file. |
| EWRAM write fix | Byte writes to work RAM no longer read the word back first. Fixes the warbling audio in Golden Sun. |
| SDRAM timing | Refresh and precharge timing follow the memory datasheet (tRP, tRFC). |
| GPIO fix for RTC games | The cartridge GPIO registers only cover the ROM once the game enables them. |
| Color Correction | Menu setting with GBA 2.2, GBA 1.6, NDS 1.6 and VBA 1.4 curves. Works with every display mode and on the Dock. |
| Force RTC (ROM Hacks) | K3V's RTC override, renamed so it is clear what it is for. |

## What was removed

- **Link cable.** The link port logic is gone to make room for rewind; the
  FPGA is nearly full. The core always reports that no cable is attached. No
  link cable, no GameCube link, no wireless adapter, no Single-Pak download
  play. If you trade Pokémon or play multiplayer, stay on K3V GBA or another
  GBA core.
- **Fast-forward audio.** Fast forward is always silent. Normal-pitch audio at
  2x was tried and audibly pumped on the device, so it was taken out again.

## Installation

1. Download `florianalber.GBAPlus_<version>.zip` from the
   [latest release](https://github.com/florianalber/gba-plus/releases/latest).
2. Merge its `Assets/`, `Cores/` and `Platforms/` folders into the root of the
   Pocket SD card. On macOS, merge by hand: Finder replaces folders instead of
   merging them.
3. Put your ROMs and `gba_bios.bin` in `/Assets/gba/common/`.

GBA Plus installs next to other GBA cores and shares their ROM, BIOS and save
folders. It needs Pocket firmware 1.2 or newer; the display modes need 2.0.

## Controls and settings

| Button | Function |
| --- | --- |
| Y | Fast forward (hold or toggle) |
| X | Rewind (hold), or turbo if Button Turbo is on |

| Setting | Options (default first) |
| --- | --- |
| Fast Forward Mode | Hold, Toggle, Disabled |
| Fast Forward Speed | 2x, Unlimited, 1.5x, 3x |
| Fast Forward Render | Stable, Fastest (may tear) |
| Rewind (X Button) | Smooth 15 s, Medium 31 s, Coarse 62 s, Off |
| Button Turbo | Disabled, Turbo A, Turbo B |
| Color Correction | Off, GBA 2.2, GBA 1.6, NDS 1.6, VBA 1.4 |
| Force RTC (ROM Hacks) | Off, On |
| Protect Cartridge Save | Off, On |

Notes:

- Rewind and Button Turbo share X. While Button Turbo is on, rewind is off.
- Rewind keeps its history in memory only. It is gone after you quit the game.
- Leave Color Correction off when you use the Pocket's "Original GBA LCD"
  display modes. Those already correct the colors, and both together correct
  twice.
- **Force RTC (ROM Hacks)** is only for games that use a real-time clock but
  are not recognized automatically. It stays on across games, so turn it off
  again for games that do not need it.

## Saves and RTC

Unchanged from K3V GBA. Saves are standard 64 or 128 KiB cartridge saves in
`/Saves/gba/common/`, so they work with other Pocket GBA cores that use the
common save folder. RTC games keep their clock state in a separate
`<game>.rtc` file next to the save; other cores ignore that file, so the clock
state does not move between cores.

Saves from K3V GBA v0.1.2 with an appended 16-byte footer migrate
automatically on the next clean exit. The bundled
[`rtc-save-tool.html`](pages/rtc-save-tool.html) can inspect or remove such a
footer locally in a browser. Back up your saves before you switch cores or
versions.

## Known limitations

- No link cable (see above), and fast forward is silent.
- Fast-forward speed depends on how much each game uses slow cartridge memory;
  not every game reaches 3x or more.
- The Fastest render mode can tear because there is no spare framebuffer.
- 64 MiB GBA Video cartridges are not supported.
- Solar, gyro, tilt and rumble cartridges are not supported.

## Reporting problems

Please name the game, its region or revision, your Pocket firmware and the
core version. If the same problem also happens in K3V GBA or openfpga-GBA, it
most likely belongs upstream.

## Building from source

Requirements: Python 3, GHDL and Icarus Verilog for the regression tests, and
Quartus Prime Lite 21.1.1 Build 850 or Docker for the bitstream.

```bash
python3 scripts/run_tests.py   # regressions
./scripts/build.sh             # build and package (build.ps1 on Windows)
```

A successful build creates `dist/florianalber.GBAPlus_<version>.zip` with
SHA-256 and provenance sidecars. Every push is built in GitHub Actions and has
to pass the regressions, a clean Quartus compile without critical warnings,
non-negative timing slack in all corners, and a resource budget of 18,050 ALMs
and 281 M10K blocks. Releases are cut by the `Release` workflow, which takes
its notes from [CHANGELOG.md](CHANGELOG.md). [AUDIT_REPORT.md](AUDIT_REPORT.md)
documents the K3V engineering audit this fork builds on.

## Credits

GBA Plus exists because of the work of others:

- [K3V GBA](https://github.com/K3v-68/k3v-gba) by K3V: the direct base of this
  fork.
- [mincer-ray/openfpga-GBA](https://github.com/mincer-ray/openfpga-GBA): the
  Pocket port K3V is derived from. The EWRAM, GPIO and color correction
  changes here follow its later releases.
- [MiSTer GBA](https://github.com/MiSTer-devel/GBA_MiSTer) by Robert Peip
  (FPGAzumSpass) and contributors: the GBA core itself.
- [BitBird GBA](https://github.com/kewalker/gba-core) by kewalker: the
  reference for cartridge play. It showed that Play Cartridge works on the
  Pocket by copying the ROM from the Game Pak into memory before the game
  starts. GBA Plus follows that approach and took from its source the
  `cartridge_adapter` value, the reading of the host's cartridge notice
  (including the undocumented Game Pak bit) and the bus timing its ROM reader
  uses, rescaled to this core's clock. The cartridge RTL here is written
  separately and handles saves differently: the game talks to the save chip in
  the cartridge directly instead of importing the save and writing it back.
- [Analogue openFPGA](https://www.analogue.co/developer),
  [analogue-pocket-utils](https://github.com/agg23/analogue-pocket-utils) and
  [budude2/openfpga-GBC](https://github.com/budude2/openfpga-GBC).

## License and provenance

The core is distributed under GPL-3.0-or-later, with GPL-2.0 parts from the
MiSTer core and Analogue and Intel framework files under their own terms. The
full source for every release is this repository at the release tag.
Copyright, licensing and import provenance are kept in [LICENSE](LICENSE),
[LICENSES](LICENSES), [NOTICE](NOTICE) and the individual source headers.

GBA Plus is not affiliated with or endorsed by Nintendo, Analogue, K3V or the
upstream projects.
