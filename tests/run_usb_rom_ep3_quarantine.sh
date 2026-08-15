#!/bin/sh
set -eu

repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
sim_out=${TMPDIR:-/tmp}/usb_rom_ep3_quarantine_tb.out

iverilog -g2001 -Wall \
    -s usb_rom_ep3_quarantine_tb \
    -o "$sim_out" \
    "$repo_dir/esp32t/src/rtl/USB/USBUVCUART/usb_rom_protocol.v" \
    "$repo_dir/tests/usb_rom_ep3_quarantine_tb.v"
vvp "$sim_out"
