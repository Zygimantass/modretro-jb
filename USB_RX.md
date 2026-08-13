# Chromatic USB receive bridge

This branch keeps the factory 480 Mbit/s composite USB device and taps its
existing CDC-ACM OUT endpoint (`0x03`). The USB bridge does not replace the
Gowin USB PHY, device controller, descriptors, UVC/UAC paths, or ESP32 serial
path. The Gowin 1.9.12 compatibility baseline has the separate audio-filter
change described below.

Host bytes normally continue to the ESP32 UART. A CGB game can opt into the
new route and receive those bytes through a 64-byte asynchronous FIFO.

## Game Boy interface

| Register | Access | Meaning |
| --- | --- | --- |
| `FF74` | write | Write `C3` to enable USB-to-GB routing. Any other value disables it. |
| `FF73` | read | `C1` when enabled and a byte is ready; `C0` when enabled and empty. |
| `FF72` | read | Return and consume the next USB byte. |

The registers retain their stock behavior until `C3` is written to `FF74`.
Disabling the bridge flushes its cross-clock FIFO so stale data is not replayed
on the next session. The host should stop sending before the game disables the
bridge because bytes already buffered by the factory EP3 FIFO cannot be tagged
with their intended route.

## Build and SRAM-load

The `main` branch of this fork starts from ModRetro v18.8 and includes the
Gowin 1.9.12 compatibility
changes from [t-chamb's compatibility commit](https://github.com/t-chamb/chromatic_fpga/commit/4dbaf7743a63e8b078bec14a89016ec593eb1790).

From that branch:

```sh
tools/run_gowin_isolated.sh status
tools/run_gowin_isolated.sh sync-source
tools/run_gowin_isolated.sh build-floating
tools/run_gowin_isolated.sh fetch .build/vendor-usb-rx/evt1_x2.fs
tools/run_gowin_isolated.sh fetch-reports .build/vendor-usb-rx/reports
tools/run_gowin_isolated.sh flash-sram .build/vendor-usb-rx/evt1_x2.fs
```

`flash-sram` is deliberately reversible: power-cycling the Chromatic reloads
the persistent factory image. Do not use `--write-flash` until the console,
cartridge path, USB functions, and bridge have had a longer hardware soak.

On the machine used for this work, the final hardware-tested build made on
2026-08-13 is at
`.build/vendor-usb-rx-v18.8-gowin-1.9.12.02-final/evt1_x2.fs` with SHA-256:

```text
a5505008f9591f9d3d88fc0a65cf4ddd84aeb7c3e56c3a7cad2aa6f1cd6c11f0
```

It routed with zero errors and zero unrouted nets. Its logic payload is
byte-for-byte identical to the earlier SRAM-tested build; only the generated
timestamp in the bitstream header differs. The new USB 60 MHz to Game Boy 16.777 MHz
crossing is declared asynchronous and meets its intended CDC contract. Gowin
still reports legacy inter-domain setup, encrypted-SoftPHY hold, and reset
recovery violations, so this is an SRAM test image rather than a globally
timing-clean persistent release.

The final image was loaded into SRAM and verified on hardware: the GW5A-25
remained visible over JTAG, the factory `Chromatic - Player 01` composite device
enumerated at 480 Mbit/s, CDC created `/dev/cu.usbmodem0123456783`, UVC exposed
the camera, and UAC exposed two channels at 44.1 kHz. Sending CDC bytes also
succeeded. End-to-end consumption at `FF72` still needs the demo ROM below on a
compatible flash cartridge before persistent FPGA programming.

The `.build` directory is intentionally ignored and is not present in a fresh
checkout. The hardware-tested image and reports are published in the
[`usb-rx-v0.1.0` release](https://github.com/Zygimantass/modretro-jb/releases/tag/usb-rx-v0.1.0),
or the image can be reproduced with the commands above.

One non-USB behavior differs from factory v18.8: the 1.9.12 compatibility
patch bypasses the resource-heavy IIR audio filter and emits signed core audio
scaled by four. UVC, UAC, CDC, the screen, and the cartridge datapath otherwise
remain in the stock design.

## Demo ROM and sender

Build the CGB-only demo with RGBDS:

```sh
make -C examples/usb-rx-demo
```

Run `examples/usb-rx-demo/usb_rx_demo.gb` from a compatible flash cartridge.
It writes `C3` to `FF74` and displays received bytes as hexadecimal digits.
Send bytes from macOS or Linux with:

```sh
python3 tools/send_usb.py --text "hello Chromatic"
python3 tools/send_usb.py --hex "00 01 fe ff"
```

Pass `--port /dev/cu.usbmodem...` if more than one serial device is present.
While a game has enabled the bridge, the CDC payload is intentionally diverted
from the ESP32 UART. Disabling it restores the factory UART route.

## Recovery

On the test machine, the original 4 MiB W25Q32 image was backed up before
testing, and no persistent write was performed. The local official v18.8 image
used for the SRAM A/B test is `.build/recovery/v18.8_20251224.fs` with SHA-256:

```text
7f5c7811d260f850dfba408178748a5c1aab803f7419bcb34adde70395a7a8af
```

That recovery file is also ignored and is not distributed by this repository.

If an SRAM image misbehaves, disconnect power and reconnect it. The factory
image will load again from the untouched W25Q32 flash.
