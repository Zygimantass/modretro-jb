#!/usr/bin/env python3

import argparse
import glob
import os
import termios
import time
import tty


def find_port() -> str:
    patterns = (
        "/dev/cu.usbmodem*",
        "/dev/cu.usbserial*",
        "/dev/ttyACM*",
        "/dev/ttyUSB*",
    )
    ports = sorted({port for pattern in patterns for port in glob.glob(pattern)})
    if len(ports) != 1:
        found = ", ".join(ports) if ports else "none"
        raise SystemExit(f"expected one USB serial port, found: {found}; pass --port")
    return ports[0]


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Send bytes to the Chromatic USB CDC interface")
    parser.add_argument("--port", help="serial device; auto-detected when exactly one exists")
    parser.add_argument("--delay", type=float, default=0.25, help="seconds to wait after opening the port")
    payload = parser.add_mutually_exclusive_group(required=True)
    payload.add_argument("--text", help="UTF-8 text to send")
    payload.add_argument("--hex", help="hex bytes, for example '48 65 6c 6c 6f'")
    payload.add_argument("--file", help="file whose bytes should be sent")
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    port = args.port or find_port()
    if args.text is not None:
        data = args.text.encode()
    elif args.hex is not None:
        data = bytes.fromhex(args.hex)
    else:
        with open(args.file, "rb") as source:
            data = source.read()

    fd = os.open(port, os.O_RDWR | os.O_NOCTTY)
    try:
        tty.setraw(fd)
        attrs = termios.tcgetattr(fd)
        attrs[4] = termios.B115200
        attrs[5] = termios.B115200
        termios.tcsetattr(fd, termios.TCSANOW, attrs)
        time.sleep(args.delay)

        sent = 0
        while sent < len(data):
            sent += os.write(fd, data[sent:])
    finally:
        os.close(fd)

    print(f"sent {len(data)} bytes to {port}")


if __name__ == "__main__":
    main()
