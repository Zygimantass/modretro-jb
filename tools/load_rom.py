#!/usr/bin/env python3
"""Upload and run a 32 KiB ROM-only Game Boy image over Chromatic USB CDC.

The loader uses a deliberately small FPGA protocol.  A 16-byte token claims
the shared CDC route, compact one-byte commands control the loader, and the ROM
itself is sent as one raw 32 KiB ordered stream.  USB already supplies packet
CRC, retry, ordering, and flow control, so the FPGA does not duplicate those
features.
"""

from __future__ import annotations

import argparse
import glob
import struct
import sys
import time
import zlib
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Optional, Sequence


CLAIM_TOKEN = b"PARADIGM-ROM" + bytes((0x01, 0xC3, 0x5A, 0xA5))
RESPONSE_MAGIC = b"PR"

OP_QUERY = ord("Q")
OP_ABORT = ord("A")
OP_BEGIN = ord("B")
OP_COMMIT = ord("C")  # Device-generated after the raw stream.
OP_RUN = ord("R")
OP_RELEASE = ord("X")

STATUS_OK = 0x00
STATUS_BAD_OPCODE = 0x02
STATUS_BAD_STATE = 0x03
STATUS_BAD_SIZE = 0x07

ROM_BYTES = 32 * 1024
DEFAULT_CHUNK_BYTES = 4096
MAX_CHUNK_BYTES = ROM_BYTES
MAX_SYNC_BYTES = 64 * 1024
MAX_UNEXPECTED_RESPONSES = 4

ROM_MAPPER_OFFSET = 0x147
ROM_SIZE_OFFSET = 0x148
RAM_SIZE_OFFSET = 0x149
HEADER_CHECKSUM_OFFSET = 0x14D
NINTENDO_LOGO = bytes.fromhex(
    "ce ed 66 66 cc 0d 00 0b 03 73 00 83 00 0c 00 0d "
    "00 08 11 1f 88 89 00 0e dc cc 6e e6 dd dd d9 99 "
    "bb bb 67 63 6e 0e ec cc dd dc 99 9f bb b9 33 3e"
)

BEGIN_METADATA = struct.Struct("<II")

STATUS_NAMES = {
    STATUS_OK: "OK",
    STATUS_BAD_OPCODE: "BAD_OPCODE",
    STATUS_BAD_STATE: "BAD_STATE",
    STATUS_BAD_SIZE: "BAD_SIZE",
    0x81: "BACKEND_START_SIZE",
    0x82: "BACKEND_ABORTED",
    0x83: "BACKEND_TRANSFER_SIZE",
    0x84: "BACKEND_CRC32",
    0x85: "BACKEND_NINTENDO_LOGO",
    0x86: "BACKEND_CARTRIDGE_TYPE",
    0x87: "BACKEND_ROM_SIZE",
    0x88: "BACKEND_HEADER_CHECKSUM",
    0x89: "BACKEND_RAM_SIZE",
    0x8F: "BACKEND_UNSPECIFIED",
}


class LoaderError(RuntimeError):
    """Base class for user-facing loader failures."""


class RomValidationError(LoaderError):
    """The selected file is outside the virtual-cartridge profile."""


class ProtocolError(LoaderError):
    """The device did not follow the USB ROM loader protocol."""


class ProtocolTimeout(ProtocolError):
    """The serial transport timed out."""


class ResponseError(ProtocolError):
    """A compact response was malformed or could not be synchronized."""


class DeviceError(ProtocolError):
    """The device returned a compact error response."""

    def __init__(self, response: "Response") -> None:
        status = STATUS_NAMES.get(response.status, f"0x{response.status:02x}")
        super().__init__(
            f"device rejected opcode 0x{response.opcode & 0x7F:02x}: {status}"
        )
        self.response = response


@dataclass(frozen=True)
class Response:
    opcode: int
    status: int


@dataclass(frozen=True)
class UploadResult:
    bytes_loaded: int
    crc32: int
    chunks: int
    release_confirmed: bool


def crc32(data: bytes, initial: int = 0) -> int:
    """Return unsigned CRC-32/ISO-HDLC, compatible with zlib and the RTL."""

    return zlib.crc32(data, initial) & 0xFFFFFFFF


def encode_response(opcode: int, status: int) -> bytes:
    """Encode the four-byte device response format (primarily for tests)."""

    if not 0 <= opcode <= 0xFF or not 0 <= status <= 0xFF:
        raise ValueError("response opcode and status must fit in one byte")
    return RESPONSE_MAGIC + bytes((opcode | 0x80, status))


def decode_response(encoded: bytes) -> Response:
    """Decode one complete four-byte device response."""

    if len(encoded) != 4:
        raise ResponseError(f"compact response is {len(encoded)} bytes, expected 4")
    if encoded[:2] != RESPONSE_MAGIC:
        raise ResponseError(f"bad compact response magic {encoded[:2]!r}")
    return Response(opcode=encoded[2], status=encoded[3])


def validate_rom(rom: bytes) -> None:
    """Enforce the deliberately narrow virtual-cartridge profile."""

    if len(rom) != ROM_BYTES:
        raise RomValidationError(
            f"loader requires exactly {ROM_BYTES} bytes (32 KiB); got {len(rom)}"
        )
    if rom[0x104:0x134] != NINTENDO_LOGO:
        raise RomValidationError(
            "invalid Nintendo logo bytes at header 0x104..0x133; the boot ROM "
            "and FPGA commit validation require the standard logo"
        )
    mapper = rom[ROM_MAPPER_OFFSET]
    if mapper != 0x00:
        raise RomValidationError(
            f"unsupported cartridge type 0x{mapper:02x} at header 0x147; "
            "the loader accepts ROM ONLY (0x00)"
        )
    rom_size_code = rom[ROM_SIZE_OFFSET]
    if rom_size_code != 0x00:
        raise RomValidationError(
            f"unsupported ROM size code 0x{rom_size_code:02x} at header 0x148; "
            "32 KiB must use 0x00"
        )
    ram_size_code = rom[RAM_SIZE_OFFSET]
    if ram_size_code != 0x00:
        raise RomValidationError(
            f"unsupported cartridge RAM code 0x{ram_size_code:02x} at header "
            "0x149; the loader has no cartridge RAM"
        )
    checksum = 0
    for value in rom[0x134:HEADER_CHECKSUM_OFFSET]:
        checksum = (checksum - value - 1) & 0xFF
    encoded_checksum = rom[HEADER_CHECKSUM_OFFSET]
    if encoded_checksum != checksum:
        raise RomValidationError(
            f"invalid header checksum 0x{encoded_checksum:02x} at 0x14d; "
            f"calculated 0x{checksum:02x}"
        )


class RomLoader:
    """Client for the compact claim/command/raw-stream protocol."""

    def __init__(
        self,
        serial_port: object,
        *,
        chunk_size: int = DEFAULT_CHUNK_BYTES,
    ) -> None:
        if not 1 <= chunk_size <= MAX_CHUNK_BYTES:
            raise ValueError(f"chunk_size must be between 1 and {MAX_CHUNK_BYTES}")
        self.serial = serial_port
        self.chunk_size = chunk_size

    def _read_exact(self, size: int) -> bytes:
        result = bytearray()
        while len(result) < size:
            try:
                piece = self.serial.read(size - len(result))
            except OSError as exc:
                raise ProtocolTimeout(f"serial read failed: {exc}") from exc
            if not piece:
                raise ProtocolTimeout(
                    f"timed out after receiving {len(result)} of {size} bytes"
                )
            result.extend(piece)
        return bytes(result)

    def _read_response(self) -> Response:
        magic_position = 0
        for _ in range(MAX_SYNC_BYTES):
            value = self._read_exact(1)[0]
            if value == RESPONSE_MAGIC[magic_position]:
                magic_position += 1
                if magic_position == len(RESPONSE_MAGIC):
                    return decode_response(RESPONSE_MAGIC + self._read_exact(2))
            else:
                magic_position = 1 if value == RESPONSE_MAGIC[0] else 0
        raise ResponseError(f"could not find {RESPONSE_MAGIC!r} response framing")

    def _receive_expected(self, opcode: int) -> Response:
        expected_opcode = opcode | 0x80
        unexpected = []
        for _ in range(MAX_UNEXPECTED_RESPONSES):
            response = self._read_response()
            if response.opcode == expected_opcode:
                if response.status != STATUS_OK:
                    raise DeviceError(response)
                return response
            unexpected.append(f"0x{response.opcode:02x}")
        raise ResponseError(
            "received only stale/unexpected compact responses: " + ", ".join(unexpected)
        )

    def _write_all(self, data: bytes) -> None:
        written = 0
        while written < len(data):
            try:
                count = self.serial.write(data[written:])
            except OSError as exc:
                raise ProtocolTimeout(f"serial write failed: {exc}") from exc
            if count is None or count <= 0:
                raise ProtocolTimeout(
                    f"timed out after sending {written} of {len(data)} bytes"
                )
            written += count
        try:
            self.serial.flush()
        except OSError as exc:
            raise ProtocolTimeout(f"serial flush failed: {exc}") from exc

    def _command(
        self,
        opcode: int,
        payload: bytes = b"",
        *,
        preamble: bytes = b"",
    ) -> Response:
        # Commands are intentionally sent once.  There is no sequence/replay
        # cache in the small FPGA protocol, so retrying after an ambiguous
        # timeout could execute BEGIN, RUN, or RELEASE twice.
        self._write_all(preamble + bytes((opcode,)) + payload)
        return self._receive_expected(opcode)

    def _reset_input_buffer(self) -> None:
        reset = getattr(self.serial, "reset_input_buffer", None)
        if reset is not None:
            reset()

    def _best_effort_cleanup(self) -> None:
        """Best-effort cleanup while the device is certainly in command mode."""

        try:
            self._command(OP_ABORT)
        except Exception:
            return
        try:
            self._command(OP_RELEASE)
        except Exception:
            pass

    def upload(
        self,
        rom: bytes,
        *,
        keep_claimed: bool = False,
        progress: Optional[Callable[[int, int], None]] = None,
        warning: Optional[Callable[[str], None]] = None,
    ) -> UploadResult:
        """Upload, validate, run, and normally release the shared CDC route."""

        validate_rom(rom)
        image_crc = crc32(rom)
        session_confirmed = False
        raw_stream_started = False
        transition_ambiguous = False
        safe_command_state = False
        chunks = 0

        self._reset_input_buffer()

        try:
            self._command(OP_QUERY, preamble=CLAIM_TOKEN)
            session_confirmed = True
            safe_command_state = True

            # Always clear a candidate or abandoned backend hold before BEGIN.
            self._command(OP_ABORT)
            safe_command_state = False
            raw_stream_started = True
            try:
                self._command(
                    OP_BEGIN,
                    BEGIN_METADATA.pack(len(rom), image_crc),
                )
            except DeviceError:
                # An explicit BEGIN rejection proves the parser never entered
                # raw-stream mode.  A timeout is ambiguous and must not inject
                # A/X bytes that could be consumed as ROM payload.
                raw_stream_started = False
                safe_command_state = True
                raise

            if progress is not None:
                progress(0, len(rom))
            for offset in range(0, len(rom), self.chunk_size):
                chunk = rom[offset : offset + self.chunk_size]
                self._write_all(chunk)
                chunks += 1
                if progress is not None:
                    progress(offset + len(chunk), len(rom))

            # COMMIT is implicit: after the 32768th raw byte the backend checks
            # total size, CRC, and cartridge header, then emits opcode C.
            try:
                self._receive_expected(OP_COMMIT)
            except DeviceError:
                # A received error response proves that the parser has left
                # raw-stream mode, so compact cleanup commands are safe again.
                raw_stream_started = False
                safe_command_state = True
                raise
            raw_stream_started = False
            safe_command_state = True

            # RUN responds only after the synchronized Game Boy reset/enable
            # transition has completed, not merely when it was requested.
            safe_command_state = False
            transition_ambiguous = True
            try:
                self._command(OP_RUN)
            except DeviceError:
                # Any explicit RUN response puts the parser back in command
                # mode.  A timeout can leave it waiting for the backend, where
                # queued cleanup bytes would later leak to the legacy route.
                transition_ambiguous = False
                safe_command_state = True
                raise
            transition_ambiguous = False
            safe_command_state = True

            release_confirmed = False
            if not keep_claimed:
                try:
                    self._command(OP_RELEASE)
                    release_confirmed = True
                    safe_command_state = False
                except (ProtocolError, OSError) as exc:
                    if warning is not None:
                        warning(
                            "ROM is running, but the final CDC RELEASE reply was "
                            f"not confirmed: {exc}"
                        )

            return UploadResult(len(rom), image_crc, chunks, release_confirmed)
        except BaseException:
            if session_confirmed and safe_command_state:
                self._best_effort_cleanup()
            elif raw_stream_started and warning is not None:
                warning(
                    "raw ROM transfer was interrupted; command bytes cannot be "
                    "sent safely until the FPGA inactivity timeout releases the "
                    "CDC route"
                )
            elif transition_ambiguous and warning is not None:
                warning(
                    "RUN completion is ambiguous; cleanup commands were not "
                    "queued because the FPGA may still be waiting for its "
                    "reset handshake and will release CDC on inactivity"
                )
            raise


def _import_pyserial():
    try:
        import serial  # type: ignore[import-not-found]
        from serial.tools import list_ports  # type: ignore[import-not-found]
    except ImportError as exc:
        raise LoaderError(
            "pyserial is required; install it with `python3 -m pip install pyserial`"
        ) from exc
    return serial, list_ports


def find_port() -> str:
    """Find one likely Chromatic CDC port, refusing ambiguous selections."""

    _, list_ports = _import_pyserial()
    port_infos = list(list_ports.comports())
    chromatic = []
    for info in port_infos:
        description = " ".join(
            str(value or "")
            for value in (
                getattr(info, "description", ""),
                getattr(info, "manufacturer", ""),
                getattr(info, "product", ""),
            )
        ).lower()
        if getattr(info, "vid", None) == 0x374E or any(
            word in description for word in ("chromatic", "modretro")
        ):
            chromatic.append(info.device)
    chromatic = sorted(set(chromatic))
    if len(chromatic) == 1:
        return chromatic[0]
    if len(chromatic) > 1:
        raise LoaderError(
            "found multiple Chromatic CDC ports: "
            + ", ".join(chromatic)
            + "; pass --port"
        )

    patterns = (
        "/dev/cu.usbmodem*",
        "/dev/cu.usbserial*",
        "/dev/ttyACM*",
        "/dev/ttyUSB*",
    )
    conventional = sorted({port for pattern in patterns for port in glob.glob(pattern)})
    if len(conventional) == 1:
        return conventional[0]

    visible = sorted({getattr(info, "device", "") for info in port_infos})
    found = ", ".join(port for port in visible if port) or "none"
    raise LoaderError(
        f"could not uniquely select the Chromatic CDC port (visible: {found}); "
        "pass --port"
    )


def open_serial(port: str, baudrate: int, timeout: float):
    """Open CDC with modem-control outputs inactive to avoid ESP reset signals."""

    serial, _ = _import_pyserial()
    connection = serial.Serial()
    connection.port = port
    connection.baudrate = baudrate
    connection.timeout = timeout
    connection.write_timeout = timeout
    connection.rtscts = False
    connection.dsrdtr = False
    connection.dtr = False
    connection.rts = False
    connection.open()
    return connection


class ProgressReporter:
    def __init__(self) -> None:
        self.started = time.monotonic()
        self.interactive = sys.stderr.isatty()

    def __call__(self, sent: int, total: int) -> None:
        elapsed = max(time.monotonic() - self.started, 1e-9)
        percent = sent * 100.0 / total
        rate = sent / elapsed / 1024.0
        line = f"upload {sent:5d}/{total} bytes ({percent:5.1f}%) {rate:7.1f} KiB/s"
        if self.interactive:
            ending = "\n" if sent == total else ""
            print("\r" + line, end=ending, file=sys.stderr, flush=True)
        else:
            print(line, file=sys.stderr)


def positive_float(value: str) -> float:
    parsed = float(value)
    if parsed <= 0:
        raise argparse.ArgumentTypeError("must be greater than zero")
    return parsed


def nonnegative_int(value: str) -> int:
    parsed = int(value)
    if parsed < 0:
        raise argparse.ArgumentTypeError("must be zero or greater")
    return parsed


def chunk_size_arg(value: str) -> int:
    parsed = int(value)
    if not 1 <= parsed <= MAX_CHUNK_BYTES:
        raise argparse.ArgumentTypeError(f"must be between 1 and {MAX_CHUNK_BYTES}")
    return parsed


def parse_args(argv: Optional[Sequence[str]] = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Load and run a 32 KiB ROM-only .gb image over Chromatic USB"
    )
    parser.add_argument("rom", type=Path, help="32 KiB mapper-0 Game Boy ROM")
    parser.add_argument("--port", help="CDC serial device; auto-detected by default")
    parser.add_argument("--baudrate", type=int, default=115200)
    parser.add_argument(
        "--timeout",
        type=positive_float,
        default=1.0,
        help="read/write timeout in seconds (default: 1.0)",
    )
    parser.add_argument(
        "--chunk-size",
        type=chunk_size_arg,
        default=DEFAULT_CHUNK_BYTES,
        help=(
            "host progress/write chunk size; wire data remains one raw stream "
            f"(default: {DEFAULT_CHUNK_BYTES})"
        ),
    )
    parser.add_argument(
        "--open-delay",
        type=nonnegative_int,
        default=250,
        metavar="MILLISECONDS",
        help="delay after opening CDC (default: 250)",
    )
    parser.add_argument(
        "--keep-claimed",
        action="store_true",
        help="skip explicit RELEASE (the FPGA inactivity timeout still releases it)",
    )
    parser.add_argument("--quiet", action="store_true", help="hide upload progress")
    return parser.parse_args(argv)


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = parse_args(argv)
    try:
        rom = args.rom.read_bytes()
        validate_rom(rom)
        port = args.port or find_port()
        connection = open_serial(port, args.baudrate, args.timeout)
        try:
            if args.open_delay:
                time.sleep(args.open_delay / 1000.0)
            loader = RomLoader(connection, chunk_size=args.chunk_size)
            result = loader.upload(
                rom,
                keep_claimed=args.keep_claimed,
                progress=None if args.quiet else ProgressReporter(),
                warning=lambda message: print(f"warning: {message}", file=sys.stderr),
            )
        finally:
            connection.close()
    except (OSError, LoaderError, ValueError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1

    release = "CDC released" if result.release_confirmed else "CDC claim retained"
    if not args.keep_claimed and not result.release_confirmed:
        release = "CDC release unconfirmed"
    print(
        f"running {args.rom} ({result.bytes_loaded} bytes, "
        f"CRC32 {result.crc32:08x}, {result.chunks} chunks); {release}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
