# Building the BootROM

1. Install RGBDS (see https://rgbds.gbdev.io/).

2. Ensure `rgbasm`, `rgblink`, `rgbgfx`, a C compiler, and Python 3 are on
   your path.

3. Run `make`.

The build renders `paradigm_mark.svg` deterministically onto the 128x24 CGB
tile canvas, compresses it, assembles the ROM, updates `cgb_boot.mif.vmem`, and
checks both the 2048-byte ROM limit and the logo's RLE round trip.

The BootROM is restricted to 2048 bytes to limit impact on BlockRAM.

See the repository-level `BOOT_LOGO.md` for behavior, FPGA build, SRAM loading,
and hardware-validation status.
