#!/usr/bin/env python3
"""Hardware-free tests for tools/load_rom.py and the compact wire contract."""

from __future__ import annotations

import importlib.util
import sys
import unittest
from collections import Counter
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("load_rom", ROOT / "tools/load_rom.py")
assert SPEC is not None and SPEC.loader is not None
load_rom = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = load_rom
SPEC.loader.exec_module(load_rom)


def make_rom() -> bytes:
    rom = bytearray((index * 29 + 7) & 0xFF for index in range(load_rom.ROM_BYTES))
    rom[0x104:0x134] = load_rom.NINTENDO_LOGO
    rom[load_rom.ROM_MAPPER_OFFSET] = 0x00
    rom[load_rom.ROM_SIZE_OFFSET] = 0x00
    rom[load_rom.RAM_SIZE_OFFSET] = 0x00
    checksum = 0
    for value in rom[0x134 : load_rom.HEADER_CHECKSUM_OFFSET]:
        checksum = (checksum - value - 1) & 0xFF
    rom[load_rom.HEADER_CHECKSUM_OFFSET] = checksum
    return bytes(rom)


class FakeSerial:
    """Small claim/command/raw-stream peer with pyserial's I/O surface."""

    def __init__(
        self,
        *,
        max_read: int | None = None,
        max_write: int | None = None,
    ) -> None:
        self.max_read = max_read
        self.max_write = max_write
        self.inbound = bytearray()
        self.outbound = bytearray()
        self.claimed = False
        self.mode = "scan"
        self.expected_size = 0
        self.expected_crc = 0
        self.image = bytearray()
        self.committed = False
        self.run_count = 0
        self.command_counts: Counter[int] = Counter()
        self.command_log: list[int] = []
        self.begin_metadata: list[tuple[int, int]] = []
        self.silent: set[int] = set()
        self.commit_status = load_rom.STATUS_OK
        self.run_status = load_rom.STATUS_OK
        self.prefix_next_response = b""
        self.stop_accepting_after_raw: int | None = None
        self.reset_input_count = 0
        self.closed = False

    def reset_input_buffer(self) -> None:
        self.reset_input_count += 1
        self.outbound.clear()

    def flush(self) -> None:
        pass

    def close(self) -> None:
        self.closed = True

    def write(self, data: bytes) -> int:
        if (
            self.mode == "raw"
            and self.stop_accepting_after_raw is not None
            and len(self.image) >= self.stop_accepting_after_raw
        ):
            return 0

        count = len(data) if self.max_write is None else min(len(data), self.max_write)
        if self.mode == "raw" and self.stop_accepting_after_raw is not None:
            count = min(count, self.stop_accepting_after_raw - len(self.image))
        if count <= 0:
            return 0
        self.inbound.extend(data[:count])
        self._consume()
        return count

    def read(self, size: int) -> bytes:
        if not self.outbound:
            return b""
        count = min(size, len(self.outbound))
        if self.max_read is not None:
            count = min(count, self.max_read)
        result = bytes(self.outbound[:count])
        del self.outbound[:count]
        return result

    def _queue_response(self, opcode: int, status: int = load_rom.STATUS_OK) -> None:
        if opcode in self.silent:
            return
        if self.prefix_next_response:
            self.outbound.extend(self.prefix_next_response)
            self.prefix_next_response = b""
        self.outbound.extend(load_rom.encode_response(opcode, status))

    def _claim_if_present(self) -> bool:
        position = self.inbound.find(load_rom.CLAIM_TOKEN)
        if position < 0:
            keep = min(len(self.inbound), len(load_rom.CLAIM_TOKEN) - 1)
            if len(self.inbound) > keep:
                del self.inbound[:-keep]
            return False
        del self.inbound[: position + len(load_rom.CLAIM_TOKEN)]
        self.claimed = True
        self.mode = "command"
        return True

    def _consume(self) -> None:
        while True:
            if not self.claimed:
                if not self._claim_if_present():
                    return

            if self.mode == "raw":
                needed = load_rom.ROM_BYTES - len(self.image)
                if not self.inbound:
                    return
                take = min(needed, len(self.inbound))
                self.image.extend(self.inbound[:take])
                del self.inbound[:take]
                if len(self.image) != load_rom.ROM_BYTES:
                    return

                status = self.commit_status
                if status == load_rom.STATUS_OK and (
                    self.expected_size != load_rom.ROM_BYTES
                    or load_rom.crc32(bytes(self.image)) != self.expected_crc
                ):
                    status = 0x84
                self.committed = status == load_rom.STATUS_OK
                self.mode = "command"
                self._queue_response(load_rom.OP_COMMIT, status)
                continue

            if not self.inbound:
                return
            opcode = self.inbound[0]
            command_size = 1 + (
                load_rom.BEGIN_METADATA.size if opcode == load_rom.OP_BEGIN else 0
            )
            if len(self.inbound) < command_size:
                return
            command = bytes(self.inbound[:command_size])
            del self.inbound[:command_size]
            self.command_counts[opcode] += 1
            self.command_log.append(opcode)

            if opcode == load_rom.OP_QUERY:
                self._queue_response(opcode)
            elif opcode == load_rom.OP_ABORT:
                self.image.clear()
                self.expected_size = 0
                self.expected_crc = 0
                self.committed = False
                self._queue_response(opcode)
            elif opcode == load_rom.OP_BEGIN:
                size, checksum = load_rom.BEGIN_METADATA.unpack(command[1:])
                self.begin_metadata.append((size, checksum))
                if size != load_rom.ROM_BYTES:
                    self._queue_response(opcode, load_rom.STATUS_BAD_SIZE)
                else:
                    self.expected_size = size
                    self.expected_crc = checksum
                    self.image.clear()
                    self.committed = False
                    self._queue_response(opcode)
                    self.mode = "raw"
            elif opcode == load_rom.OP_RUN:
                if not self.committed:
                    self._queue_response(opcode, load_rom.STATUS_BAD_STATE)
                else:
                    self.run_count += 1
                    self.committed = False
                    self._queue_response(opcode, self.run_status)
            elif opcode == load_rom.OP_RELEASE:
                self._queue_response(opcode)
                self.claimed = False
                self.mode = "scan"
            else:
                self._queue_response(opcode, load_rom.STATUS_BAD_OPCODE)


class WireTests(unittest.TestCase):
    def test_known_crc_vector(self) -> None:
        self.assertEqual(load_rom.crc32(b"123456789"), 0xCBF43926)

    def test_claim_token_and_compact_response(self) -> None:
        self.assertEqual(
            load_rom.CLAIM_TOKEN.hex(),
            "504152414449474d2d524f4d01c35aa5",
        )
        encoded = load_rom.encode_response(load_rom.OP_QUERY, 0)
        self.assertEqual(encoded, b"PR\xd1\x00")
        self.assertEqual(
            load_rom.decode_response(encoded),
            load_rom.Response(opcode=0xD1, status=0),
        )

    def test_malformed_compact_response_is_rejected(self) -> None:
        with self.assertRaisesRegex(load_rom.ResponseError, "expected 4"):
            load_rom.decode_response(b"PR\xd1")
        with self.assertRaisesRegex(load_rom.ResponseError, "magic"):
            load_rom.decode_response(b"NO\xd1\x00")

    def test_begin_metadata_is_little_endian(self) -> None:
        self.assertEqual(
            load_rom.BEGIN_METADATA.pack(32768, 0x12345678),
            bytes.fromhex("0080000078563412"),
        )


class RomValidationTests(unittest.TestCase):
    def test_accepts_exact_rom_only_profile(self) -> None:
        load_rom.validate_rom(make_rom())

    def test_rejects_wrong_length(self) -> None:
        with self.assertRaisesRegex(load_rom.RomValidationError, "exactly 32768"):
            load_rom.validate_rom(make_rom()[:-1])

    def test_rejects_mapper(self) -> None:
        rom = bytearray(make_rom())
        rom[load_rom.ROM_MAPPER_OFFSET] = 0x01
        with self.assertRaisesRegex(load_rom.RomValidationError, "cartridge type"):
            load_rom.validate_rom(bytes(rom))

    def test_rejects_bad_logo(self) -> None:
        rom = bytearray(make_rom())
        rom[0x104] ^= 0x01
        with self.assertRaisesRegex(load_rom.RomValidationError, "Nintendo logo"):
            load_rom.validate_rom(bytes(rom))

    def test_rejects_header_size_code(self) -> None:
        rom = bytearray(make_rom())
        rom[load_rom.ROM_SIZE_OFFSET] = 0x01
        with self.assertRaisesRegex(load_rom.RomValidationError, "ROM size code"):
            load_rom.validate_rom(bytes(rom))

    def test_rejects_cartridge_ram(self) -> None:
        rom = bytearray(make_rom())
        rom[load_rom.RAM_SIZE_OFFSET] = 0x02
        with self.assertRaisesRegex(load_rom.RomValidationError, "RAM code"):
            load_rom.validate_rom(bytes(rom))

    def test_rejects_bad_header_checksum(self) -> None:
        rom = bytearray(make_rom())
        rom[load_rom.HEADER_CHECKSUM_OFFSET] ^= 0x01
        with self.assertRaisesRegex(load_rom.RomValidationError, "header checksum"):
            load_rom.validate_rom(bytes(rom))


class UploadTests(unittest.TestCase):
    def test_complete_raw_upload_with_partial_serial_io(self) -> None:
        rom = make_rom()
        serial = FakeSerial(max_read=1, max_write=113)
        progress: list[tuple[int, int]] = []
        result = load_rom.RomLoader(serial, chunk_size=1024).upload(
            rom, progress=lambda sent, total: progress.append((sent, total))
        )

        self.assertEqual(bytes(serial.image), rom)
        self.assertEqual(serial.run_count, 1)
        self.assertFalse(serial.claimed)
        self.assertEqual(result.bytes_loaded, len(rom))
        self.assertEqual(result.crc32, load_rom.crc32(rom))
        self.assertEqual(result.chunks, 32)
        self.assertTrue(result.release_confirmed)
        self.assertEqual(progress[0], (0, len(rom)))
        self.assertEqual(progress[-1], (len(rom), len(rom)))
        self.assertEqual(len(progress), 33)
        self.assertEqual(
            serial.command_log,
            [
                load_rom.OP_QUERY,
                load_rom.OP_ABORT,
                load_rom.OP_BEGIN,
                load_rom.OP_RUN,
                load_rom.OP_RELEASE,
            ],
        )
        self.assertNotIn(load_rom.OP_COMMIT, serial.command_log)
        self.assertEqual(
            serial.begin_metadata,
            [(len(rom), load_rom.crc32(rom))],
        )

    def test_response_scanner_skips_uart_noise_and_stale_response(self) -> None:
        serial = FakeSerial(max_read=1)
        serial.prefix_next_response = b"esp noise P?" + load_rom.encode_response(
            load_rom.OP_RUN, 0
        )
        result = load_rom.RomLoader(serial).upload(make_rom())
        self.assertTrue(result.release_confirmed)
        self.assertEqual(serial.command_counts[load_rom.OP_QUERY], 1)

    def test_commit_crc_error_is_reported_and_cleanup_is_safe(self) -> None:
        serial = FakeSerial()
        serial.commit_status = 0x84
        with self.assertRaisesRegex(load_rom.DeviceError, "BACKEND_CRC32"):
            load_rom.RomLoader(serial).upload(make_rom())
        self.assertEqual(serial.run_count, 0)
        self.assertEqual(
            serial.command_log[-2:], [load_rom.OP_ABORT, load_rom.OP_RELEASE]
        )
        self.assertFalse(serial.claimed)

    def test_interrupted_raw_stream_is_not_polluted_with_commands(self) -> None:
        serial = FakeSerial()
        serial.stop_accepting_after_raw = 5000
        warnings: list[str] = []
        with self.assertRaisesRegex(load_rom.ProtocolTimeout, "sending"):
            load_rom.RomLoader(serial).upload(make_rom(), warning=warnings.append)
        self.assertEqual(len(serial.image), 5000)
        self.assertEqual(
            serial.command_log,
            [load_rom.OP_QUERY, load_rom.OP_ABORT, load_rom.OP_BEGIN],
        )
        self.assertEqual(len(warnings), 1)
        self.assertIn("inactivity timeout", warnings[0])

    def test_lost_begin_ack_is_not_polluted_with_cleanup_commands(self) -> None:
        serial = FakeSerial()
        serial.silent.add(load_rom.OP_BEGIN)
        warnings: list[str] = []
        with self.assertRaises(load_rom.ProtocolTimeout):
            load_rom.RomLoader(serial).upload(make_rom(), warning=warnings.append)
        self.assertEqual(
            serial.command_log,
            [load_rom.OP_QUERY, load_rom.OP_ABORT, load_rom.OP_BEGIN],
        )
        self.assertEqual(len(serial.image), 0)
        self.assertEqual(serial.mode, "raw")
        self.assertEqual(len(warnings), 1)
        self.assertIn("inactivity timeout", warnings[0])

    def test_release_timeout_is_warning_after_successful_run(self) -> None:
        serial = FakeSerial()
        serial.silent.add(load_rom.OP_RELEASE)
        warnings: list[str] = []
        result = load_rom.RomLoader(serial).upload(make_rom(), warning=warnings.append)
        self.assertEqual(serial.run_count, 1)
        self.assertFalse(result.release_confirmed)
        self.assertEqual(len(warnings), 1)
        self.assertIn("ROM is running", warnings[0])

    def test_keep_claimed_skips_release(self) -> None:
        serial = FakeSerial()
        result = load_rom.RomLoader(serial).upload(make_rom(), keep_claimed=True)
        self.assertTrue(serial.claimed)
        self.assertFalse(result.release_confirmed)
        self.assertEqual(serial.command_counts[load_rom.OP_RELEASE], 0)

    def test_query_timeout_is_not_retried(self) -> None:
        serial = FakeSerial()
        serial.silent.add(load_rom.OP_QUERY)
        with self.assertRaises(load_rom.ProtocolTimeout):
            load_rom.RomLoader(serial).upload(make_rom())
        self.assertEqual(serial.command_counts[load_rom.OP_QUERY], 1)

    def test_run_error_does_not_retry_run(self) -> None:
        serial = FakeSerial()
        serial.run_status = 0x8F
        with self.assertRaisesRegex(load_rom.DeviceError, "BACKEND_UNSPECIFIED"):
            load_rom.RomLoader(serial).upload(make_rom())
        self.assertEqual(serial.run_count, 1)
        self.assertEqual(serial.command_counts[load_rom.OP_RUN], 1)

    def test_lost_run_ack_does_not_queue_cleanup_behind_run(self) -> None:
        serial = FakeSerial()
        serial.silent.add(load_rom.OP_RUN)
        warnings: list[str] = []
        with self.assertRaises(load_rom.ProtocolTimeout):
            load_rom.RomLoader(serial).upload(make_rom(), warning=warnings.append)
        self.assertEqual(serial.run_count, 1)
        self.assertEqual(
            serial.command_log,
            [load_rom.OP_QUERY, load_rom.OP_ABORT, load_rom.OP_BEGIN, load_rom.OP_RUN],
        )
        self.assertEqual(len(warnings), 1)
        self.assertIn("RUN completion is ambiguous", warnings[0])


if __name__ == "__main__":
    unittest.main()
