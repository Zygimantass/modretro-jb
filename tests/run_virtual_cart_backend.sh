#!/usr/bin/env bash

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sim_dir="$(mktemp -d "${TMPDIR:-/tmp}/virtual-cart-backend.XXXXXX")"
trap 'find "$sim_dir" -mindepth 1 -delete; rmdir "$sim_dir"' EXIT

run_test() {
  local name="$1"
  shift
  iverilog -g2012 -s "$name" -o "$sim_dir/$name" "$@"
  vvp "$sim_dir/$name"
}

run_test virtual_cart_rom_loader_tb \
  "$repo_root/esp32t/src/rtl/EMU/virtual_cart_rom_loader.sv" \
  "$repo_root/tests/virtual_cart_rom_loader_tb.sv"

run_test virtual_cart_mbc0_cache_tb \
  "$repo_root/esp32t/src/rtl/EMU/virtual_cart_mbc0_cache.sv" \
  "$repo_root/tests/virtual_cart_mbc0_cache_tb.sv"

run_test virtual_cart_bus_data_hold_tb \
  "$repo_root/esp32t/src/rtl/EMU/virtual_cart_bus_data_hold.sv" \
  "$repo_root/tests/virtual_cart_bus_data_hold_tb.sv"

run_test cart_hold_tb \
  "$repo_root/esp32t/src/rtl/EMU/cart.v" \
  "$repo_root/tests/cart_hold_tb.sv"

run_test virtual_cart_run_control_tb \
  "$repo_root/esp32t/src/rtl/EMU/virtual_cart_run_control.sv" \
  "$repo_root/tests/virtual_cart_run_control_tb.sv"

run_test virtual_cart_reset_sync_tb \
  "$repo_root/esp32t/src/rtl/EMU/virtual_cart_run_control.sv" \
  "$repo_root/tests/virtual_cart_reset_sync_tb.sv"

run_test virtual_cart_upload_bridge_tb \
  "$repo_root/esp32t/src/rtl/USB/USBUVCUART/sync_fifo/usb_fifo.v" \
  "$repo_root/esp32t/src/rtl/EMU/virtual_cart_rom_loader.sv" \
  "$repo_root/esp32t/src/rtl/EMU/virtual_cart_upload_bridge.sv" \
  "$repo_root/tests/virtual_cart_upload_bridge_tb.sv"
