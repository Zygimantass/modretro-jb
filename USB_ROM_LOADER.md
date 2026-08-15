# USB virtual cartridge loader

This experimental image can receive a Game Boy ROM over the Chromatic's
existing USB CDC interface, store it in volatile PSRAM, switch the core to that
virtual cartridge, and restart through the normal CGB boot path. No flash cart
is needed.

The current target is intentionally narrow: exactly 32 KiB, cartridge type
`00` (ROM ONLY), ROM-size code `00`, and no cartridge RAM. MBC1, MBC3, MBC5,
saves, and ROMs larger than 32 KiB are not implemented yet.

Both layers are volatile. Power-cycling clears the uploaded ROM, and loading the
FPGA image into SRAM leaves the factory flash untouched.

## Hardware-validation status

The `usb-rom-loader-v0.1.0-rc1` candidate was exercised on a physical
Chromatic on 2026-08-14. The exact SRAM image has SHA-256
`751bc68f44f395c0b5bac5468f791a0d349c1c15627a3c4d648046246cba68c3`.
It accepted the bundled 32 KiB demo ROM, completed `RUN`, returned CDC to the
legacy route, and rendered two independently sent byte bursts. In one
uninterrupted ROM run, `00 01 FE FF` produced `0001FEFF`; sending
`12 34 AB CD` next produced the exact cumulative string
`0001FEFF1234ABCD`. This end-to-end hardware smoke test exercises the CDC
upload path, PSRAM-backed MBC0 execution across multiple 256-byte cache lines,
synchronized core reset/boot, and ordered `FF73`/`FF72` receive. It is not a
readback verification of every PSRAM byte or a compatibility test beyond the
stated 32 KiB ROM-only profile.

The image was built with Gowin V1.9.12.02 for
`GW5A-EV25UG256CC1/I0`, device revision A. Placement, routing, and bitstream
generation completed without errors or unrouted nets, but the design is not
globally timing-clean: legacy cartridge/core setup, stock USB SoftPHY hold,
and reset-recovery violations remain. The 60 MHz USB domain reports only
60.226 MHz Fmax, a 0.38% margin. The candidate is therefore approved only for
recoverable SRAM testing, not persistent flash. The bitstream and reports are
published in the
[`usb-rom-loader-v0.1.0-rc1` prerelease](https://github.com/Zygimantass/modretro-jb/releases/tag/usb-rom-loader-v0.1.0-rc1).

## Safe first run

Remove the physical cartridge before testing this development image. Once a
virtual ROM is activated, the FPGA disables the physical cartridge bus: read,
write, and chip-select are inactive, the cartridge clock is low, and the data
bus is not driven. Testing with an empty slot still gives the simplest recovery
path while this logic is new.

For the exact hardware-tested candidate, download the prerelease asset, verify
its hash, and load it into SRAM:

```sh
mkdir -p .build/usb-rom-loader-rc1
curl -L \
  -o .build/usb-rom-loader-rc1/evt1_x2.fs \
  https://github.com/Zygimantass/modretro-jb/releases/download/usb-rom-loader-v0.1.0-rc1/evt1_x2.fs
printf '%s  %s\n' \
  751bc68f44f395c0b5bac5468f791a0d349c1c15627a3c4d648046246cba68c3 \
  .build/usb-rom-loader-rc1/evt1_x2.fs | shasum -a 256 -c -
tools/run_gowin_isolated.sh flash-sram \
  .build/usb-rom-loader-rc1/evt1_x2.fs
```

To rebuild the matching FPGA source instead:

```sh
tools/run_gowin_isolated.sh status
tools/run_gowin_isolated.sh sync-source
tools/run_gowin_isolated.sh check-source
tools/run_gowin_isolated.sh build-floating
tools/run_gowin_isolated.sh fetch .build/usb-rom-loader/evt1_x2.fs
tools/run_gowin_isolated.sh fetch-reports .build/usb-rom-loader/reports
tools/run_gowin_isolated.sh flash-sram .build/usb-rom-loader/evt1_x2.fs
```

Use a Gowin-issued license and `build` instead of `build-floating` if desired.
See [GOWIN_ISOLATED_BUILD.md](GOWIN_ISOLATED_BUILD.md) for that setup. The
`flash-sram` step is reversible: disconnecting and reconnecting power loads the
untouched factory image again. Do not use `--write-flash` for this image.

Install the one host dependency in a virtual environment:

```sh
python3 -m venv .venv-rom-loader
source .venv-rom-loader/bin/activate
python -m pip install pyserial
```

After the composite USB device re-enumerates, load a ROM:

```sh
python tools/load_rom.py game.gb
```

If port discovery is ambiguous, select the CDC data port explicitly:

```sh
python tools/load_rom.py game.gb --port /dev/cu.usbmodem0123456783
```

On Linux the port is normally `/dev/ttyACM0`. The baud rate is not meaningful
to USB CDC bulk transport, but 115200 is requested for compatibility with the
existing interface.

The uploader validates the file before claiming CDC: exact byte length,
Nintendo logo, cartridge type, ROM-size code, RAM-size code, and Game Boy
header checksum. It prints host-side write progress while the image streams.
Success means the complete image CRC and header were accepted, the virtual
cartridge was activated, and the Game Boy core completed its reset handshake.

By default the tool releases CDC ownership after `RUN`; the virtual cartridge
keeps running. This lets a loaded game opt into the existing `FF72`/`FF73` USB
receive bridge described in [USB_RX.md](USB_RX.md). For example:

```sh
python tools/load_rom.py examples/usb-rx-demo/usb_rx_demo.gb
sleep 1
python tools/send_usb.py --text "hello Chromatic"
```

The delay gives the normal CGB boot and demo initialization time to write
`C3` to `FF74`. Bytes sent earlier still follow the factory ESP32 UART route.

`--keep-claimed` skips the explicit release for protocol debugging. The FPGA's
sub-second inactivity timeout still releases an idle claim, and a power cycle
is the reliable recovery path if a development session becomes confused.

Useful transport controls are:

```text
--timeout SECONDS    serial read/write timeout (default 1.0)
--chunk-size BYTES   host write/progress grouping, 1..32768 (default 4096)
--quiet              suppress upload progress
```

## What happens during an upload

1. The host sends the 16-byte claim token. Until that exact token matches, CDC
   OUT traffic follows the factory-compatible ESP32/game receive route and CDC
   IN traffic comes from the existing ESP UART path.
2. `QUERY` confirms that the loader owns the route. The host always sends
   `ABORT` next to clear an old candidate or abandoned backend hold.
3. `BEGIN` supplies the fixed image size and whole-file CRC. It acknowledges
   only after the complete Game Boy core is held at a safe clock boundary and
   the backend is ready.
4. The host sends exactly 32768 raw ROM bytes. A one-byte cross-clock mailbox
   applies backpressure while the backend writes 16-bit words into the inactive
   PSRAM slot and computes a serial whole-image CRC.
5. After the final byte, the FPGA performs an implicit `COMMIT`. Its response is
   emitted only after the byte count, whole-image CRC, Nintendo logo, cartridge
   type, ROM-size byte, RAM-size byte, and header checksum have been validated.
6. `RUN` atomically selects the committed slot, enables the virtual cartridge,
   resets the whole core for multiple enabled clock cycles, and acknowledges
   only after the cross-clock reset sequence completes.
7. `RELEASE` returns CDC to its legacy route without clearing the running
   virtual ROM. Its four response bytes enter the USB IN path before ownership
   changes; if only this final response is lost, the host warns rather than
   falsely reporting that the already-running ROM failed.

No partially transferred image is activated. If a failure occurs while the
FPGA is in command mode, the host can send best-effort `ABORT` and `RELEASE`.
During the raw 32 KiB stream every byte value is ROM data, so injecting a
command would corrupt the image. An interrupted raw transfer instead recovers
through the FPGA inactivity timeout; power-cycling is the unconditional fallback.
If cartridge detect resets the loader mid-packet, the EP3 FIFOs are flushed and
the route remains quarantined until roughly 0.28 seconds of RX silence, so a
late packet tail cannot leak into the ESP UART or `FF72` bridge.

## Compact wire protocol

The protocol is intentionally a thin control layer over USB CDC. USB already
provides packet CRC, retransmission, ordering, and flow control, while the
backend independently checks the entire ROM. Removing a second framed protocol,
2 KiB rollback buffer, sequence cache, and packet CRC is necessary because the
GW5AT design is already close to its logic limit.

All multi-byte integers are unsigned little-endian. The host first sends this
raw 16-byte claim token:

```text
50 41 52 41 44 49 47 4d 2d 52 4f 4d 01 c3 5a a5
 P  A  R  A  D  I  G  M  -  R  O  M
```

Bytes that only partially match the token are replayed byte-for-byte to the
legacy route. The loader consumes bytes only after all 16 token bytes match.

### Commands

| Byte | ASCII | Name | Bytes that follow |
| ---: | :---: | --- | --- |
| `51` | `Q` | `QUERY` | none |
| `41` | `A` | `ABORT` | none |
| `42` | `B` | `BEGIN` | image size `u32`, whole-image CRC32 `u32` |
| `52` | `R` | `RUN` | none |
| `58` | `X` | `RELEASE` | none |

`BEGIN` accepts only the little-endian size bytes `00 80 00 00`. After its
successful response, the next 32768 bytes are the ROM image with no per-chunk
headers. The FPGA then generates the `COMMIT` response with opcode byte `c3`;
the host does not send a `C` command.

Every command acknowledgement and the implicit commit result is four bytes:

| Offset | Size | Field |
| ---: | ---: | --- |
| 0 | 2 | ASCII `PR` (`50 52`) |
| 2 | 1 | command byte OR `80` |
| 3 | 1 | status |

This makes the successful upload exchange, excluding the ROM payload itself:

```text
host:   PARADIGM-ROM 01 c3 5a a5  Q
device: 50 52 d1 00
host:   A
device: 50 52 c1 00
host:   B  00 80 00 00  <whole CRC32, little-endian>
device: 50 52 c2 00
host:   <exactly 32768 raw ROM bytes>
device: 50 52 c3 00
host:   R
device: 50 52 d2 00
host:   X
device: 50 52 d8 00
```

Defined compact parser statuses are:

| Value | Name |
| ---: | --- |
| `00` | `OK` |
| `02` | `BAD_OPCODE` |
| `03` | `BAD_STATE` |
| `07` | `BAD_SIZE` |

The backend may return additional nonzero status values. Hosts must treat every
unknown nonzero status as a device error. The current virtual-cartridge backend
uses `81` through `89` for its start-size, abort, transfer-size, CRC, logo,
cartridge-type, ROM-size, header-checksum, and RAM-size checks respectively, and
`8f` for an unspecified backend failure.

There are deliberately no command retries, sequence numbers, or replay cache.
The host sends only one command at a time and waits for its acknowledgement.
Repeating a command after an ambiguous timeout could repeat a state transition,
so the reference host instead reports the failure and relies on inactivity
release or power-cycle recovery. USB transport errors below CDC are already
retried by USB, and corruption that somehow survives transport is rejected by
the whole-image CRC before `RUN`.

## Tests

Host tests use an in-memory serial peer; no console, pyserial installation, or
ROM file is required:

```sh
python3 -m unittest discover -s tests -p 'test_load_rom.py' -v
```

The direct RTL parser test, actual `usb_rx_buf` burst integration regression,
virtual-cartridge backend simulations, and real GBse/T80 FF72 timing regression
are separate. The final test requires GHDL:

```sh
tests/run_usb_rom_protocol.sh
tests/run_usb_rom_protocol_fifo.sh
tests/run_usb_rom_ep3_quarantine.sh
tests/run_virtual_cart_backend.sh
tests/run_gbse_ff72_timing.sh
```

## Troubleshooting

- A timeout on `QUERY` usually means the stock FPGA image is running, the wrong
  CDC port was selected, or another process owns the port. The factory image
  does not understand the claim token or compact `PR` replies.
- A validation error is local; the uploader has not claimed CDC or changed the
  running cartridge.
- A backend `CRC32`, transfer-size, or header error stops before activation.
  Start a new upload after the error response and verify the selected port and
  USB cable.
- If a raw upload is interrupted, wait for the inactivity release before
  trying again. If the console or USB device remains unresponsive, disconnect
  and reconnect power. This restores the persistent factory FPGA image and
  clears PSRAM.
