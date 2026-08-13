# Paradigm CGB boot splash

This branch displays the supplied Paradigm mark during the Chromatic's
internal CGB boot-ROM stage. It is not an FPGA bootloader: the GW5A configures
first, the Game Boy core runs its 2 KiB internal CGB ROM, and that ROM unmaps
itself through `FF50` before the cartridge starts at `0100`.

## Behavior

- The source artwork is `paradigm_mark.svg`, using the exact path supplied for
  this experiment.
- The mark is rendered as a two-color 128x24 CGB tile image and compressed into
  the boot ROM.
- The splash remains for 60 VBlanks, about 1.0 second. The physical backlight
  becomes available roughly halfway through that interval on a cold boot.
- The existing cartridge checks, palette selection, register finalization, and
  `FF50` handoff remain in the normal preboot path.
- Waiting for the splash necessarily changes free-running timing state such as
  `DIV`/`LY` phase compared with v18.8's nearly instant fast boot.

The assembled ROM ends at `07FB`, leaving five bytes in the physical 2 KiB
BRAM. The compressed mark is 99 bytes and is checked to expand to exactly the
384-byte tile payload.

## Rebuild the boot ROM

Install RGBDS (`rgbasm`, `rgblink`, and `rgbgfx`), a C compiler, and Python 3,
then initialize the repository submodule and rebuild:

```sh
git submodule update --init --recursive
make -C esp32t/src/rtl/EMU/CORE/BootROMs clean bootroms
```

The build deterministically renders the SVG, fixes the CGB tile order, runs the
local RLE compressor, assembles the ROM, regenerates
`cgb_boot.mif.vmem`, and verifies:

- the ROM is exactly 2048 bytes and the VMEM decodes to the same 2048 bytes;
- the RLE consumes the complete stream and round-trips to the tile payload;
- the compressed asset stays within its reviewed 100-byte budget.

The FPGA build consumes the generated `cgb_boot.mif.vmem`, not the assembly
source directly, so commit both when changing the splash.

## Build the FPGA image

Use the isolated Gowin environment described in
[GOWIN_ISOLATED_BUILD.md](GOWIN_ISOLATED_BUILD.md):

```sh
tools/run_gowin_isolated.sh status
tools/run_gowin_isolated.sh sync-source
tools/run_gowin_isolated.sh check-source
tests/run_usb_cdc_rx_bridge.sh
tools/run_gowin_isolated.sh build-floating
tools/run_gowin_isolated.sh fetch .build/paradigm-boot-logo/evt1_x2.fs
tools/run_gowin_isolated.sh fetch-reports .build/paradigm-boot-logo/reports
```

This dense build uses Gowin placement option 1, "routability priority." With
the previous placement setting the logo-modified design left 11 nets unrouted;
option 1 routed successfully without changing the timing-driven route option.

The reviewed V1.9.12.02 candidate has SHA-256:

```text
becb6c4fa4394e174e62a9e29492a54a92c9502591e87c8725bb53febb589c88
```

That exact image and its PnR reports are published with the
[`paradigm-boot-logo-v0.1.0-rc1` prerelease](https://github.com/Zygimantass/modretro-jb/releases/tag/paradigm-boot-logo-v0.1.0-rc1).

It completed placement, routing, and bitstream generation with zero explicit
errors and zero unrouted nets. The main, Game Boy, USB 60 MHz, and SoftPHY 120
MHz domains all exceed their requested Fmax. Gowin still reports pre-existing
inter-domain setup, SoftPHY hold, and reset-recovery violations, so the result
is not globally timing-clean and is not a persistent-flash release.

## Load reversibly

With the Chromatic powered on and connected over USB:

```sh
openFPGALoader --detect --cable gwu2x
openFPGALoader --write-sram --cable gwu2x .build/paradigm-boot-logo/evt1_x2.fs
```

Or use the wrapper's equivalent command:

```sh
tools/run_gowin_isolated.sh flash-sram .build/paradigm-boot-logo/evt1_x2.fs
```

Power-cycle the console to return to the persistent factory image. Do not use
`openFPGALoader --write-flash` for this candidate.

The bitstream has passed synthesis, PnR, generated-ROM integrity checks, and
review of its timing reports. It has not yet been visually observed on a
physical Chromatic because the console was no longer visible on the USB bus at
the final load attempt. The corresponding GitHub release is therefore marked
as a prerelease.

## Warm-reset caveat

The stock top-level design blanked the backlight for the entire boot-ROM
interval. This branch allows the backlight once panel initialization completes
so the cold-boot splash is visible. Because that backlight latch remains set,
a Game Boy-core-only warm reset can briefly expose VRAM setup before the mark
is ready. A future refinement can add an explicit splash-ready signal if a
perfectly blank warm-reset transition is required.
