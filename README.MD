**This is the [FES](https://github.com/fes-system/fes) version, for the DE25-Nano.** It builds the Mega-CD and Sega CD as `mister.megacd`, from [MiSTer-devel/MegaCD_MiSTer](https://github.com/MiSTer-devel/MegaCD_MiSTer). The work is on the `fes` branch.

What FES changed:

- An optional [32X](fes/tower/README.md), written for FES (experimental). It needs the three 32X boot ROMs.
- The console's internal backup RAM is saved when you stop the game. The RAM cartridge is off.
- The region is chosen while the BIOS loads.
- The pad's buttons are where the real console's pad has them.
- FES scales and places the picture itself, so the menu has no scaler, crop or scandoubler options.
- The SDRAM controller is built around the DE25's memory chips.
- You supply the CD BIOS, the 32X boot ROMs and the discs.

Every change, with its reason, is in [fes/README.md](fes/README.md). Games tested on FES are listed at [fes-system.org](https://fes-system.org/cores/).

The rest of this page is upstream's and describes the MiSTer build. Its installation steps and some of its features don't apply to FES.

---

# [Sega MegaCD](https://en.wikipedia.org/wiki/Sega_CD) for [MiSTer Platform](https://github.com/MiSTer-devel/Main_MiSTer/wiki)

# Installation
Place BIOS to MegaCD folder with name boot.rom

# Features
About 150 games tested without long playing, US/EU regions only.

### Known issues:
- Microcosm & Ultraverse Prime (US) - graphic glitch in game
- Supreme Warrior - Ying Heung (US) - can't select 2 disk

### Supported image formats:
- CUE + single image
- CUE + multiple images (image per track)
- CHD file

### ZIP
ZIP is supported but doesn't work due to long positioning time.
So DON'T zip the images!

### CD BIOS
support BIOS per game. Place cd_bios.rom in game's folder.

### Pier Solar
Place cartridge dump named cart.rom into game's folder
