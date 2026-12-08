# Changelog

Each `## vX.Y.Z` section becomes the notes of that GitHub release.

## v0.2.0

First public release of GBA Plus, a fork of
[K3V GBA](https://github.com/K3v-68/k3v-gba) v0.1.5. Everything below is
relative to that version.

### Added

- **Rewind.** Hold X to step back through the last 15 seconds, at 4 snapshots
  per second. The **Rewind (X Button)** setting also offers 31 or 62 seconds
  with coarser steps, or off. Rewind is off while Button Turbo uses X.
- **Fast Forward Speed.** Unlimited, 1.5x, 2x or 3x. The default is 2x.
- **Color Correction.** GBA 2.2, GBA 1.6, NDS 1.6 and VBA 1.4. Works with every
  display mode and on the Dock. Off by default; leave it off with the
  "Original GBA LCD" display modes, which already correct the colors.

### Changed

- The video raster is phase-locked to the GBA's frame. This removes up to one
  frame of random input lag.
- Fast forward is always silent.
- The RTC override is now called **Force RTC (ROM Hacks)**.
- The core installs as `florianalber.GBAPlus` next to other GBA cores and
  shares their ROM, BIOS and save folders.

### Fixed

- Quitting a game while it is writing its save could leave a half-erased flash
  sector in the save file. The reset now waits until the save has drained.
- Byte writes to EWRAM no longer read the word back first. Fixes the warbling
  audio in Golden Sun.
- SDRAM refresh and precharge timing follow the datasheet (tRP, tRFC).
- Cartridge GPIO registers only cover the ROM after the game enables reading
  them, as on real hardware. This matters for RTC games.
- Timing-driven synthesis was silently disabled by a constraint error and now
  runs.

### Removed

- **Link cable support.** The link port logic was removed to make room for
  rewind. The core always reports that no cable is attached: no link cable,
  GameCube link, wireless adapter or Single-Pak download play. Use K3V GBA or
  another GBA core for those.

### Installation

Download `florianalber.GBAPlus_0.2.0.zip` below and merge its `Assets/`,
`Cores/` and `Platforms/` folders into the root of the Pocket SD card. ROMs and
`gba_bios.bin` go in `/Assets/gba/common/`. Requires Pocket firmware 1.1 or
newer (2.0 for display modes).
