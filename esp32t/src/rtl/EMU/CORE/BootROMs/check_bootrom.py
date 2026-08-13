#!/usr/bin/env python3
"""Check the fixed-size boot ROM and the logo RLE stream."""

import hashlib
import sys
from pathlib import Path


def decompress(encoded):
    output = bytearray()
    cursor = 0
    while True:
        control = encoded[cursor]
        cursor += 1
        literal_count = control & 0x0F
        repeat_count = control >> 4
        output += encoded[cursor : cursor + literal_count]
        cursor += literal_count
        if repeat_count:
            output += encoded[cursor : cursor + 1] * repeat_count
            cursor += 1
        else:
            break
    if cursor != len(encoded):
        raise ValueError("RLE stream has trailing bytes")
    return bytes(output)


def main():
    bootrom = Path(sys.argv[1]).read_bytes()
    logo = Path(sys.argv[2]).read_bytes()
    encoded = Path(sys.argv[3]).read_bytes()
    vmem = bytes(int(line, 16) for line in Path(sys.argv[4]).read_text().splitlines())
    decoded = decompress(encoded)

    checks = {
        "boot ROM must be exactly 2048 bytes": len(bootrom) == 2048,
        "VMEM must match the assembled boot ROM": vmem == bootrom,
        "logo tile stream must be exactly 384 bytes": len(logo) == 384,
        "RLE must decode to the logo tile stream": decoded == logo,
        "RLE must fit the 100-byte budget": len(encoded) <= 100,
        "RLE must match the reviewed Paradigm mark": (
            hashlib.sha256(encoded).hexdigest()
            == "46ba7b475af151c60aec6515c8cc866d34bfa2910ae34b3760a8173697630e74"
        ),
    }
    failures = [message for message, passed in checks.items() if not passed]
    if failures:
        raise SystemExit("FAIL: " + "; ".join(failures))
    print(
        f"PASS: boot ROM {len(bootrom)} bytes; "
        f"logo {len(encoded)} compressed / {len(decoded)} decoded bytes"
    )


if __name__ == "__main__":
    main()
