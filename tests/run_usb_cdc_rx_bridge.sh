#!/usr/bin/env bash

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sim_dir="$(mktemp -d "${TMPDIR:-/tmp}/chromatic-usb-bridge.XXXXXX")"
trap 'find "$sim_dir" -mindepth 1 -delete; rmdir "$sim_dir"' EXIT

iverilog -g2012 -s usb_cdc_rx_bridge_tb \
  -o "$sim_dir/usb_cdc_rx_bridge_tb" \
  "$repo_root/esp32t/src/rtl/USB/USBUVCUART/sync_fifo/usb_fifo.v" \
  "$repo_root/esp32t/src/rtl/USB/USBUVCUART/usb_cdc_rx_bridge.v" \
  "$repo_root/tests/usb_cdc_rx_bridge_tb.v"

vvp "$sim_dir/usb_cdc_rx_bridge_tb"
