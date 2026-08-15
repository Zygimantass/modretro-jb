#!/usr/bin/env bash

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sim_dir="$(mktemp -d "${TMPDIR:-/tmp}/chromatic-gbse-ff72.XXXXXX")"
trap 'find "$sim_dir" -mindepth 1 -delete; rmdir "$sim_dir"' EXIT

# Tie the behavioral timing regression below to the production gb.v logic.
# The VHDL test uses the real GBse/T80 core, while this guard prevents a source
# reversion from silently leaving only the testbench's model fixed.
python3 - "$repo_root/esp32t/src/rtl/EMU/CORE/gb.v" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
required = (
    "reg usb_bridge_ff72_read_pending;",
    "if (sel_FF72 && !cpu_rd_n_edge)",
    "usb_bridge_ff72_read_pending <= 1'b1;",
    "usb_bridge_ff72_read_pending && cpu_rd_n;",
)
missing = [fragment for fragment in required if fragment not in source]
if missing:
    raise SystemExit("production FF72 deferred-pop guard failed: " + repr(missing))
PY

ghdl_bin="${GHDL:-ghdl}"
vhdl_sources=(
  "$repo_root/esp32t/src/rtl/EMU/CORE/bus_savestates.vhd"
  "$repo_root/esp32t/src/Gameboy_MiSTer/rtl/reg_savestates.vhd"
  "$repo_root/esp32t/src/Gameboy_MiSTer/rtl/T80/T80_Pack.vhd"
  "$repo_root/esp32t/src/Gameboy_MiSTer/rtl/T80/T80_ALU.vhd"
  "$repo_root/esp32t/src/Gameboy_MiSTer/rtl/T80/T80_Reg.vhd"
  "$repo_root/esp32t/src/rtl/EMU/CORE/T80/T80_MCode.vhd"
  "$repo_root/esp32t/src/rtl/EMU/CORE/T80/T80.vhd"
  "$repo_root/esp32t/src/rtl/EMU/CORE/T80/GBse.vhd"
  "$repo_root/tests/gbse_ff72_timing_tb.vhd"
)

"$ghdl_bin" -a --std=08 --workdir="$sim_dir" "${vhdl_sources[@]}"
"$ghdl_bin" -e --std=08 --workdir="$sim_dir" gbse_ff72_timing_tb

# The first run locks in the observed failure signature. The second proves
# that consuming FF72 only after RD_n releases preserves the complete burst.
"$ghdl_bin" -r --std=08 --workdir="$sim_dir" gbse_ff72_timing_tb \
  -gdeferred_pop=false --assert-level=error
"$ghdl_bin" -r --std=08 --workdir="$sim_dir" gbse_ff72_timing_tb \
  -gdeferred_pop=true --assert-level=error

echo "PASS: GBse FF72 early-pop reproduction and deferred-pop regression"
