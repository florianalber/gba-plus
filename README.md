# GBA Plus for Analogue Pocket

[![Latest Release](https://img.shields.io/github/v/release/florianalber/gba-plus?label=latest)](https://github.com/florianalber/gba-plus/releases/latest)
[![Build](https://github.com/florianalber/gba-plus/actions/workflows/build-branch.yml/badge.svg?branch=main)](https://github.com/florianalber/gba-plus/actions/workflows/build-branch.yml)
[![Platform](https://img.shields.io/badge/platform-Analogue%20Pocket-blue)](https://openfpga-library.github.io/analogue-pocket/)

GBA Plus is an open-source Game Boy Advance core for the Analogue Pocket. It is
a fork of [K3V GBA](https://github.com/K3v-68/k3v-gba) that adds:

- **Rewind** on X, about 15 seconds back.
- **Fast forward you can actually play at**: throttled to 2x by default instead
  of running as fast as the core can go.
- **Picture Brightness**: a picture darker than the Pocket's lowest backlight
  step, for playing in the dark.
- **Macros**: Select + X plays a button sequence you wrote yourself, for
  example a soft reset up to a shiny encounter.
- **Your GBA cartridges**, played from the Pocket's slot, with a copy of the
  cartridge's save on the SD card before the game starts.
- **Link cable** for two players, for trades and two-player games.
- **Reduce Slowdown**, a CPU turbo for games that lag on a real GBA, and the
  **sensor games** (Boktai, WarioWare: Twisted!, Yoshi Topsy-Turvy) playable
  from a ROM file.
- **Fill Screen** (the whole screen of the Pocket, 16:9 on the Dock), a
  **clock or play time** in the corner of the picture, and **rumble** for ROM
  files through a DS Rumble Pak in the slot.
- **Safer saves and memory timing**: protection against corrupted saves when
  you quit a game, and SDRAM timing that follows the datasheet.

Some things K3V GBA has are gone or smaller here. See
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
| Rewind | Hold X to step back through the last 15 seconds (4 snapshots per second). Always on. |
| Throttled fast forward and slow motion | **Fast Forward Speed**: 2x (default), 3x, or 0.5x slow motion on the same button. |
| No BIOS intro | The game starts at once instead of after the GBA logo and chime. The BIOS is still used for the game's BIOS calls. |
| Speed icon | A small icon in the top right corner while fast forward (two or three arrows with a running light), slow motion (a hollow arrow) or rewind (orange arrows back) is on. The rewind arrows empty as the 15 seconds run out, and the picture gets the lines of a tape. An arrow with an M shows while a macro plays, a lock when Y or X is held off by a link partner or a saving cartridge. |
| Phase-locked video | The output raster is locked to the GBA's frame, which removes up to one frame of random input lag. |
| Save protection on exit | Quitting a game while it is still writing its save no longer leaves a half-erased flash sector in the save file. |
| EWRAM write fix | Byte writes to work RAM no longer read the word back first. Fixes the warbling audio in Golden Sun. |
| SDRAM timing | Refresh and precharge timing follow the memory datasheet (tRP, tRFC). |
| GPIO fix for RTC games | The cartridge GPIO registers only cover the ROM once the game enables them. |
| Play Cartridge | Plays a GBA cartridge from the Pocket's slot: the ROM is copied into memory behind a loading screen with the game's title and the megabytes copied, saves and cartridge hardware are used live. The cartridge on the loading screen has one of six colours, chosen by the title. |
| Macros | Select + X plays a button sequence from `macro.bin`, for example a soft reset up to a shiny encounter. Written as text on the converter page `tools/macro/index.html`. |
| Automatic RTC detection | ROM hacks with a real-time clock are recognized by their first clock command, so there is no RTC override setting to forget. |
| Cartridge save backup | Before a cartridge game starts, the save on the cartridge is copied to a file on the SD card ("SAVE > SD" on the loading screen). |
| CPU turbo | With **Reduce Slowdown** the CPU runs as fast as the core lets it, while picture, sound and timers keep their speed. Takes slowdown out of games that lag on a real GBA. |
| Sensors on buttons | For ROM files: the light on Boktai's solar sensor is a setting (**Boktai Sunlight**), L and R turn or tilt the console in WarioWare: Twisted! and Yoshi Topsy-Turvy, the D-pad tilts it in Koro Koro Puzzle. |
| Whole screen | **Fill Screen** stretches the picture over the whole screen of the Pocket, and to 16:9 on a TV in the Dock. |
| Time in the picture | **Show Time** puts the time of day, the time since the core was started or the total play time of the game into the top left corner. |
| Rumble | A ROM file of a rumble game (Drill Dozer, WarioWare: Twisted!) shakes a DS Rumble Pak that sits in the Pocket's cartridge slot. |

## What was removed

- **Link cable beyond two players.** The link port is K3V GBA's: the
  multi-player mode for two consoles, which trades and two-player games use.
  No third and fourth player, no GameCube link, no wireless adapter, no
  Single-Pak download play. While a link is up, and for about a second after,
  fast forward, slow motion, rewind and Reduce Slowdown are off: each of them would
  break the timing of the transfer.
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
| Y | Fast forward or slow motion (hold or toggle) |
| X | Rewind (hold) |
| Select + X | Start or stop the macro |

| Setting | What it does | Options (default first) |
| --- | --- | --- |
| Reset Core | Starts the game again from the beginning. | |
| Fast Forward Mode | How the Y button works: fast forward runs while you hold Y, or Y switches it on and off. | Hold, Toggle |
| Fast Forward Speed | How fast the game runs on the Y button. 0.5x is slow motion. | 2x, 3x, 0.5x (Slow Motion) |
| Reduce Slowdown | Gives the game a faster CPU, so games that stutter on a real GBA run smoothly. The game itself gets no faster. | Off, On |
| Picture Brightness | Makes the picture darker than the Pocket's lowest brightness step, for playing in the dark. | 100%, 50%, 25%, 10%, 5% |
| Fill Screen | Stretches the picture over the whole screen: the Pocket's own, or a TV in the Dock. Off keeps the shape of the GBA's screen. | Off, On |
| Show Time | Small digits in the top left corner: the time of day, the time you have played since the core was started, or the total play time of the game. | Off, Clock, This Session, Total Play Time |
| Boktai Sunlight | How much sun the solar sensor of the three Boktai games sees. No other game uses it. | 55%, and 0% to 100% in eight steps |
| Protect Cartridge Save | For Play Cartridge: the core never writes to the save chip of your cartridge. The game cannot save while it is on. | Off, On |

The Pocket's menu cannot show explanations. The core's info text on the
Pocket (`info.txt`) has the same list with one line for each setting.

Notes:

- The menu is short on purpose. Rewind is always on, and there is no button
  turbo.
- Fast forward and slow motion are silent.
- Reduce Slowdown does not make a game faster than it should be: games wait
  for the picture, and the picture keeps its speed. A game that times
  something by counting in a loop instead can run too fast with it. It is off
  while a cartridge writes its save and while a link is up.
- Picture Brightness scales the colors, so black stays as bright as the
  backlight makes it, dark scenes lose contrast and the battery lasts no
  longer.
- Fill Screen only changes the shape the Pocket's scaler draws the picture
  in; nothing is cut off. The GBA's picture is 3:2. On the Pocket's screen
  (10:9) it becomes about a third taller, on a 16:9 TV about a fifth wider.
  The Pocket switches between the two when it goes into the Dock or comes out
  of it.
- Show Time: Clock is the time of day, taken from the Pocket when the core
  starts. This Session starts again at 0:00 after the Pocket slept. Total
  Play Time adds up all sessions of a game, up to 999 hours. Play time stands
  still while the Pocket's menu is open. The total is counted whether it is
  shown or not and kept in a file next to the save (see below); with Play
  Cartridge there is no such file and it shows the time since the start.
- Boktai Sunlight is for the three Boktai games from a ROM file. With a
  cartridge the game reads the cartridge's own sensor.
- Protect Cartridge Save: games with an SRAM or 128K Flash save still load
  their save and report an error when they try to save. Games with a 64K
  Flash or EEPROM save cannot read their save while it is on and start as if
  it were empty.
- Rumble has no setting. Put a DS Rumble Pak into the Pocket's cartridge slot
  and start Drill Dozer or WarioWare: Twisted! from a ROM file. A Game Pak with
  a motor in the slot is driven the same way. The slot is left alone until a
  game switches its motor on, so a game without rumble sends nothing to a
  cartridge that happens to sit there. With Play Cartridge the game talks to
  its own cartridge, motor included.
- In WarioWare: Twisted! L and R turn the console, in Yoshi Topsy-Turvy they
  tilt it, and in Koro Koro Puzzle Happy Panechu! the D-pad tilts it as well.
  Holding the button goes to the full angle in a quarter of a second, letting
  go comes back faster. There is no setting for this; it applies to these games
  when they run from a ROM file.
- Rewind keeps its history in memory only. It is gone after you quit the game.
- There is no color correction in the core any more (it made room for
  macros). The Pocket's "Original GBA LCD" display modes correct the colors.
- A macro is one step per line of text, such as `A 120` (press A, then wait
  120 frames). To convert it, download this repository (Code > Download ZIP),
  open `tools/macro/index.html` in a browser and copy the resulting
  `macro.bin` to `/Assets/gba/florianalber.GBAPlus/`. Waits count game
  frames, so a macro keeps its timing in fast forward. Rewind or a reset stops
  it.
- The real-time clock needs no setting. Games from the built-in list start
  with it; any other game (for example a ROM hack) gets it as soon as it talks
  to the clock.

## Saves and RTC

Unchanged from K3V GBA. Saves are standard 64 or 128 KiB cartridge saves in
`/Saves/gba/common/`, so they work with other Pocket GBA cores that use the
common save folder. RTC games keep their clock state in a separate
`<game>.rtc` file next to the save; other cores ignore that file, so the clock
state does not move between cores. The total play time of a game is kept the
same way, in a 16-byte file `<game>.time`.

With **Play Cartridge** the save stays on the cartridge. Before the game
starts, the core copies it to the SD card as
`/Saves/gba/common/c_<game code><4 characters>_<0-7>.sav`, for example
`c_BPEE1A2B_3.sav`. The digit comes from the clock and changes every 18 hours,
so eight files rotate and a save that went bad does not replace all the good
copies at once. A second file, `..._L<0-7>.sav`, has a digit that changes every
24 days, so a copy from months ago is still there when a battery has died
unnoticed. The files are plain saves (512 bytes, 8, 64 or 128 KiB) that
emulators and other cores read. An empty save chip is not copied. If the
copy fails, the loading screen turns red and says "BACKUP FAILED" for a
moment, and the game starts anyway; nothing on the cartridge is changed by the copy. If the folder
`/Saves/gba/common/` does not exist, `/Saves/gba/florianalber.GBAPlus/` is
used; the Pocket does not create either of them for this. With **Protect
Cartridge Save** on, the core sends nothing to the save chip, so only SRAM
and 64K Flash saves are copied; a 128K Flash and an EEPROM can only be read
with commands.

Saves from K3V GBA v0.1.2 with an appended 16-byte footer migrate
automatically on the next clean exit. The bundled
[`rtc-save-tool.html`](pages/rtc-save-tool.html) can inspect or remove such a
footer locally in a browser. Back up your saves before you switch cores or
versions.

## Known limitations

- The link cable is for two players in multi-player mode only (see above).
- Fast forward and slow motion are silent.
- Fast-forward speed depends on how much each game uses slow cartridge memory;
  not every game reaches 3x.
- 64 MiB GBA Video cartridges are not supported.
- Rumble needs a game from a ROM file that switches a motor on its Game Pak
  (Drill Dozer, WarioWare: Twisted!) and a DS Rumble Pak in the slot. Games
  that rumble through the Game Boy Player do not.
- Total Play Time is kept for games from a ROM file only.
- Play Cartridge is tested on hardware with EEPROM-save cartridges only. SRAM
  and Flash saves are tested in simulation. Sleep and wake with a cartridge
  are untested.
- Tested in simulation only, not yet on a Pocket: the link cable, the save
  backup of an EEPROM cartridge, Fill Screen on a TV in the Dock, the total
  play time kept over a restart, and rumble. For the backup of an EEPROM
  cartridge the core has to find out which of the two EEPROM sizes is fitted;
  look at the first copy of such a cartridge before you rely on it.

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
non-negative timing slack in all corners, and a resource budget of 18,200 ALMs
and 281 M10K blocks. Releases are cut by the `Release` workflow, which takes
its notes from [CHANGELOG.md](CHANGELOG.md). [AUDIT_REPORT.md](AUDIT_REPORT.md)
documents the K3V engineering audit this fork builds on.

## Credits

GBA Plus exists because of the work of others:

- [K3V GBA](https://github.com/K3v-68/k3v-gba) by K3V: the direct base of this
  fork.
- [mincer-ray/openfpga-GBA](https://github.com/mincer-ray/openfpga-GBA): the
  Pocket port K3V is derived from. The EWRAM, GPIO and RTC detection
  changes here follow its later releases, and so does rumble: driving a DS
  Rumble Pak in the slot for a game that runs from a file, with its write
  sequence and timing.
  [spiritualized1997/openFPGA-GBA](https://github.com/spiritualized1997/openFPGA-GBA)
  has the same feature.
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
  The screen formats and the clock, session time and total time in the
  picture are ideas from BitBird GBA as well; the code for them is this
  core's own.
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
