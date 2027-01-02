# Changelog

Each `## vX.Y.Z` section becomes the notes of that GitHub release.

## Unreleased

Not yet tested on a Pocket: everything in this section.

### Changed

- **Icons that move.** The speed icon slides in from the edge and leaves its
  shadow for a moment when it goes. At 2x and 3x a light in the core's colour
  runs through the arrows, and at 0.5x the hollow arrow fills and empties
  slowly.
- **Rewind you can see.** While you rewind, the picture has the lines of a
  tape and a darker band that climbs. The two orange arrows show how much of
  the 15 seconds is left: they empty from the top and blink when you have
  reached the end.
- **Macro and lock.** An arrow with an M shows while a macro plays. A lock
  shows when Y or X does nothing, because a link partner is there or a
  cartridge is saving.
- **Show Time** has a box with round corners, and the colon of Clock blinks.
- **"GBA+"** stands in the bottom right corner for two seconds when a game
  starts from a ROM file.
- **Loading screen of Play Cartridge.** The cartridge has one of six colours,
  chosen by the game's title, and a gleam runs over it when the copy is done.
  The line below counts the megabytes copied instead of a percentage.

### Fixed

- **Loading screen of Play Cartridge.** The cartridge no longer fills to the
  top and drops back to half at 4, 8 and 16 MB; it only ever rises. An empty
  slot says "NO CARTRIDGE", a failed copy "COPY FAILED" and a failed save
  backup "BACKUP FAILED", where "100%" stood before.

## v0.6.1

Not yet tested on a Pocket: Fill Screen on a TV in the Dock. Still untested
from v0.6.0: the link cable, the save backup of an EEPROM cartridge, the
total play time kept over a restart, and rumble.

### Changed

- **A menu that says what it does.** Three settings have new names:
  **CPU Turbo** is **Reduce Slowdown**, **Time Display** is **Show Time**
  (with the options This Session and Total Play Time) and **Solar Sensor** is
  **Boktai Sunlight**. They keep the values you had set.
- **Fill Screen** (Off, On) replaces **Screen Format** and **Dock Format**.
  On stretches the picture over the whole screen of the Pocket, and to 16:9
  on a TV in the Dock, so one setting fits both places. The 4:3 format is
  gone. Fill Screen starts at Off, whatever the two old settings were.
- **Every setting explained.** The core's info text on the Pocket and the
  settings table in the README say in one line what each setting does.

### Fixed

- **Rewind icon with the time shown.** With Show Time on, part of the orange
  rewind icon was drawn white. It is orange again.

## v0.6.0

Not yet tested on a Pocket, in simulation only: the link cable, the save
backup of an EEPROM cartridge, the screen formats, the time display and
rumble.

### Added

- **Screen formats.** **Screen Format** (3:2, 4:3, Fill) stretches the picture
  on the Pocket's screen, **Dock Format** (3:2, 16:9) on a TV. The Pocket's
  scaler does the stretching; nothing is cut off. The idea comes from BitBird
  GBA.
- **Time Display** (Off, Clock, Session Time, Total Time): small digits in the
  top left corner show the time of day, the time since the core was started,
  or the play time of the game over all sessions. The total is kept in
  `/Saves/gba/common/<game>.time` for games from a ROM file; with Play
  Cartridge it counts from the start. The idea comes from BitBird GBA.
- **Rumble for ROM files.** Drill Dozer and WarioWare: Twisted! shake a DS
  Rumble Pak in the Pocket's cartridge slot, or the motor of a Game Pak that
  sits there. The slot is not touched before a game switches its motor on.
  The approach and its timing follow the GBA cores by mincer_ray and
  Spiritualized.
- **Link cable for two players.** The link port logic of K3V GBA is back:
  the multi-player mode for two consoles, which trades and two-player games
  use. While a link is up, fast forward, slow motion, rewind and CPU Turbo
  are off. No third and fourth player, GameCube link, wireless adapter or
  Single-Pak download play.
- **Cartridge save backup.** With Play Cartridge, the save on the cartridge is
  copied to `/Saves/gba/common/c_<game code>..._<0-7>.sav` before the game
  starts, with a second copy `..._L<0-7>.sav` that is replaced only every 24
  days. Works for SRAM, Flash and EEPROM cartridges; an empty save chip is
  not copied. A reproduction cartridge with a RAM behind a ROM that names a
  128K Flash is recognised and read as a RAM.
- **CPU Turbo** (Off, On): the CPU runs as fast as the core lets it while
  picture, sound and timers keep their speed, which takes slowdown out of
  games that lag on a real GBA.
- **Sensor games from a ROM file.** **Solar Sensor** sets the light for the
  Boktai games. L and R turn the console in WarioWare: Twisted! and tilt it in
  Yoshi Topsy-Turvy; the D-pad tilts it in Koro Koro Puzzle Happy Panechu!.

### Changed

- **More room in the FPGA.** The logic of the core was rebuilt to take less
  space. v0.5.0 needed 18,139 of the 18,480 ALMs of the Pocket's FPGA; this
  version needs 16,859 with everything above added. `benchmarks/area.md` has
  the measurements of each step.

### Fixed

- **Two rare forms of a CPU instruction.** A block transfer of the user's
  registers from an interrupt or exception mode (STM and LDM with `^`) moved
  only r13 and r14 correctly, and r8 to r12 in FIQ mode; the other registers
  were stored with wrong values or not loaded. Code that switches between
  tasks uses this form. A store that has its base register in the list and
  does not write it back (STM without `!`) stored a changed address. Both
  errors were in the core from the start.

## v0.5.0

### Added

- **Picture Brightness** (100%, 50%, 25%, 10%, 5%): makes the picture darker
  than the Pocket's lowest backlight step. It scales the colors, so black does
  not get darker and dark scenes lose contrast.

## v0.4.2

### Fixed

- **Cartridge saves blocked after loading a Memory or rewinding.** A Memory kept
  the cartridge's id in the same bits as the state of the sound channels. If
  sound played when it was taken, the core could take your own cartridge for
  another one and block every write to its save until **Reset Core**. Memories
  taken with an older version still load, but are not checked against the
  cartridge.

## v0.4.1

If a game stayed black with v0.3.0 or v0.4.0, check its save before you play
on: a failed start could replace the save file with an empty one.

### Fixed

- **Black screen when starting a ROM.** Since v0.3.0 the game starts without
  the BIOS intro, so its first ROM read came while the ROM cache was still
  clearing itself. The read was lost and the core waited for it forever. The
  start sequence now runs when the core is switched on, and the CPU is released
  only after it is through. ([#34](https://github.com/florianalber/gba-plus/issues/34))
- While the core hung like this it could not hand out the save, so quitting
  could leave a zero-filled `.sav` and `.rtc` file.
- RAM is cleared before a game starts and after **Reset Core**, and the serial
  mode register has the value the BIOS leaves, as on real hardware.
- With a cartridge, games marked as having no save RAM (Classic NES Series,
  some Dragon Ball Z titles) read an open bus there instead of the value they
  just wrote.

## v0.4.0

### Added

- **Macros.** Select + X plays a button sequence from the file `macro.bin`,
  for example a soft reset up to a shiny encounter; Select + X again, rewind
  or a reset stops it. You write the sequence as text, one step per line, and
  the converter page `tools/macro/index.html` turns it into `macro.bin`. To
  use the page, download the source code of this release and open the file in
  a browser. `macro.bin` goes into `/Assets/gba/florianalber.GBAPlus/`. Waits
  count game frames, so a macro keeps its timing in fast forward, and a step
  can wait a random time.

### Changed

- **Automatic RTC detection.** The **Force RTC (ROM Hacks)** setting is gone.
  The clock is visible to a game as soon as it sends its first clock command,
  so ROM hacks that add a real-time clock work without a setting, and a
  forgotten override can no longer confuse games that have no clock. Idea and
  approach from the upstream core's v2.0.0.
- The RTC ignores a command that the game breaks off by releasing chip
  select, and accepts a start while the fourth cartridge pin is high, as the
  real S-3511 does.

### Removed

- **Color Correction.** It made room for macros. The Pocket's "Original GBA
  LCD" display modes correct the colors.

## v0.3.0

### Added

- **Play Cartridge.** Choose it in the file browser to play a Game Boy Advance
  cartridge from the Pocket's slot. The ROM is copied into memory first,
  behind a loading screen with the game's title and the progress; then the
  game runs like a ROM file with rewind, Memories and fast forward. Saves, the
  clock and other cartridge hardware are used live on the cartridge. Tested
  on hardware with EEPROM-save cartridges; SRAM and Flash saves are tested in
  simulation only, sleep and wake with a cartridge are untested. There is no
  copy of the cartridge save on the SD card.
- **Protect Cartridge Save.** A setting that keeps the core from ever writing
  to the cartridge's save chip.
- **Speed icon.** A small icon in the top right corner while fast forward,
  slow motion or rewind is on.
- **Slow motion.** **Fast Forward Speed** has a new 0.5x option. It uses the
  fast-forward button and is silent, like fast forward.
- **Straight into the game.** The BIOS intro (logo and chime) is skipped: after
  loading or a reset, the game starts at once, with the CPU in the state the
  BIOS would hand over. The BIOS file is still used for the game's BIOS calls.

### Changed

- The settings menu is down from eight entries to five.
  - **Fast Forward Mode** is Hold or Toggle. "Disabled" is gone.
  - **Fast Forward Speed** is 0.5x, 2x or 3x. "Unlimited" and "1.5x" are gone.
  - **Color Correction** is Off or On, with the former "GBA 2.2" curve.
  - Rewind is always on at 15 seconds; its setting is gone.
  - Fast forward always renders complete lines (the former "Stable");
    **Fast Forward Render** is gone.
- A Pocket that still holds a removed option falls back to a remaining one:
  "Disabled" to Hold, any color curve to On. **Fast Forward Speed** starts
  at 2x again after updating.

### Removed

- **Button Turbo.** X is now rewind only.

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
