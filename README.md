# Chromatic FPGA
This repository houses the ModRetro Chromatic's FPGA design files.

For more information about the ModRetro Chromatic, please see visit [ModRetro.com](https://modretro.com/).

## This fork

This fork adds two experimental features while preserving the factory Gowin USB
PHY/controller and building from the v18.8 console design:

- [USB_RX.md](USB_RX.md): receive host bytes through the existing USB CDC OUT
  endpoint and expose them to a CGB game.
- [BOOT_LOGO.md](BOOT_LOGO.md): display a static Paradigm mark during the
  internal CGB boot-ROM stage before cartridge execution begins.

The reproducible, isolated Gowin environment is documented in
[GOWIN_ISOLATED_BUILD.md](GOWIN_ISOLATED_BUILD.md). Published bitstreams are
SRAM test images: power-cycling restores the factory image. Do not write these
experimental builds to persistent flash.

## Setup

### Repository

This project builds upon the open source work provided by the Game Boy `MiSTer` project. When checking out this repository, make sure to run the following command as this repository submodules the Game Boy `MiSTer` project.

```bash
git submodule update --init --recursive
```

### Gowin Development Environment

This branch is built and tested with the full/Standard Gowin FPGA Designer
V1.9.12.02. See [GOWIN_ISOLATED_BUILD.md](GOWIN_ISOLATED_BUILD.md) for the
prepared Linux build environment and exact package checksum.

You will also need to apply for a local license with Gowin through their website:
https://www.gowinsemi.com/en/support/license

The license expires after one year and will require reactivation.

You will receive an email within a few minutes with a `.lic` file attached. Run the Gowin IDE and install the license when it prompts you. You'll need to close and re-open the GOWIN IDE if everything was successful.

## Building
Once in the IDE, load `evt1_x2.gprj` project and click on the green recycle-like button icon to run synthesis and PnR. This will take about 5-10 minutes to complete.

## Flashing
Flashing can be performed using the official [Gowin Programmer](https://www.gowinsemi.com/en/) software or the [`openFPGALoader`](https://github.com/trabucayre/openFPGALoader) utility through the Chromatic's USB interface. The Gowin Programmer requires the installation of the GWU2X device driver.

Note:
1. The Chromatic must be powered on for either tool to detect the FPGA. This means the power switch is in the **ON** position.
2. If using `openFPGALoader`, the tool must be compiled with support for the Gowin GWU2X cable.

### Example Using `openFPGALoader`
**Detect the Chromatic FPGA While Powered On**
```bash
openFPGALoader --detect --cable gwu2x
```

You will see an output similar to:
```
empty
User requested: 6000000 real frequency is 6000000
index 0:
        idcode 0x1281b
        manufacturer Gowin
        family GW5A
        model  GW5A-25
        irlength 8
```

**Loading a custom image into volatile SRAM**

```bash
openFPGALoader --write-sram --cable gwu2x <file>
```

Here, `<file>` refers to the generated bitstream file. This file can be found at `esp32t/impl/pnr/evt1_x2.fs`.

Power-cycling restores the persistent factory image. Do not use
`--write-flash` for an experimental image; follow the feature-specific safety
and recovery notes in [USB_RX.md](USB_RX.md).

## Custom Modifications

When modifying the RTL design, please also update the 14-bit FPGA version within [esp32t/src/rtl/BSP/system_monitor.sv] around line 384 (see `version`).

This will ensure you can always using the [ModRetro Update Tool](https://modretro.com/pages/downloads#mrupdater) to restore your Chromatic to the latest official release.

The USB-only and boot-logo candidates in this fork intentionally share the
experimental `18.9` debug marker. Their exact Git commits and bitstream hashes,
rather than a vendor-style version bump, identify the two closely related SRAM
test images.

## Issues
Please submit all issues and bug reports through our [Contact Form](https://modretro.com/pages/contact).

## Attributions
- [GOWIN Semiconductor](https://www.gowinsemi.com/en/)
- [MiSTer](https://github.com/MiSTer-devel/Gameboy_MiSTer)

## Special Thanks
- [rayjt9] For their palette improvements to the BootROM.
