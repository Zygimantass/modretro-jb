#!/usr/bin/env bash

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sim_dir="$(mktemp -d "${TMPDIR:-/tmp}/chromatic-usb-rom-protocol.XXXXXX")"
trap 'find "$sim_dir" -mindepth 1 -delete; rmdir "$sim_dir"' EXIT

iverilog -g2001 -Wall -s usb_rom_protocol_tb \
  -o "$sim_dir/usb_rom_protocol_tb" \
  "$repo_root/esp32t/src/rtl/USB/USBUVCUART/usb_rom_protocol.v" \
  "$repo_root/tests/usb_rom_protocol_tb.v"

vvp "$sim_dir/usb_rom_protocol_tb"
