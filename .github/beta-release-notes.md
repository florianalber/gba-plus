**Test build, not a release.** It adds one thing to GBA Plus v0.2.0: playing a Game Boy Advance cartridge from the Pocket's slot.

> The game writes straight to the save chip in your cartridge, exactly as it would on a GBA. Before each start the core copies an SRAM or Flash save to the SD card (see below); EEPROM saves are not copied, so back those up yourself. Loading a Memory or rewinding and then saving in the game replaces the save on the cartridge.

## Install

Download `GBAPlus-<tag>.zip` below and merge its `Cores/` and `Platforms/` folders into the root of the Pocket SD card. It installs as **GBAPlusBeta** next to GBA Plus and other GBA cores and uses the same `gba_bios.bin` in `/Assets/gba/common/`. Requires Pocket firmware 1.2 or newer.

## Try it

1. Insert a GBA cartridge, open GBAPlusBeta and choose **Play Cartridge** in the file browser.
2. A loading screen with the game's title shows for 2 to 6 seconds while the ROM is copied and the save is backed up, then the BIOS logo appears.
3. Check that your existing save loads, save in the game, quit the core, start it again and check that the new save is there.

## What works, what does not

- Rewind, Memories, fast forward and Color Correction work as with a ROM file. Fast forward pauses for a moment while the game saves.
- SRAM, Flash and EEPROM saves go to the cartridge.
- The cartridge's own clock, solar sensor, gyro and rumble are driven by the game directly, like the save chip. This is new and untested on hardware.
- While the cartridge is copied, blocks light up below the title; all 128 stand for 32 MB, so small games start before the grid is full. Red blocks that stay mean the cartridge was not read: clean the contacts and try again. Yellow blocks mean the Pocket reports no Game Boy Advance cartridge in the slot (empty, or a Game Boy or Game Boy Color cartridge, which this core cannot play).
- Save backup: before the game starts, an SRAM or Flash save is copied to `/Saves/gba/common/c_<game code><checksum>_<0-7>.sav`, rotating through eight files per cartridge (the digit changes about every 18 hours). If the backup fails, the blocks turn red for about 3 seconds and the game starts anyway.
- Sleep, Memories and rewind wait until the game has finished writing its save, so a state is never taken in the middle of a save.
- A Memory or sleep state remembers which cartridge it was made with. If you wake up or load it with a different cartridge in the slot, the blocks turn red and the core does not write to that cartridge until you reset it.
- Setting **Protect Cartridge Save**: when on, the core never writes to the save chip. Games with SRAM or 128K Flash saves (for example the Pokémon games) still load their save and report an error when saving. Games with 64K Flash or EEPROM saves cannot read their save while it is on and start as if empty.
- Sleep and wake with a cartridge is untested on hardware.

## Please report

Open an [issue](https://github.com/florianalber/gba-plus/issues) with: game and region, original or reproduction cartridge, save type if you know it, Pocket firmware, how long loading took, and what happened (did it boot, did the old save load, did a new save survive a restart).

## Credits

Cartridge play follows the approach of [BitBird GBA](https://github.com/kewalker/gba-core) by kewalker, which was the reference for this work. See the README and NOTICE for what was taken from it and what is separate.
