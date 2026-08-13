#!/usr/bin/env python3
"""Check the headless Gowin Tcl against the checked-in GUI project state."""

from __future__ import annotations

import difflib
import json
import re
import sys
from pathlib import Path
from xml.etree import ElementTree


ROOT = Path(__file__).resolve().parents[1]
PROJECT_DIR = ROOT / "esp32t"
GPRJ_PATH = PROJECT_DIR / "evt1_x2.gprj"
TCL_PATH = PROJECT_DIR / "build_evt1_x2_headless.tcl"
LEGACY_TCL_PATH = PROJECT_DIR / "build_evt1_x2.tcl"
CONFIG_PATH = PROJECT_DIR / "impl" / "evt1_x2_process_config.json"

ADD_FILE_RE = re.compile(
    r'^\s*add_file\s+-type\s+(\S+)\s+"([^"]+)"\s*$', re.MULTILINE
)
SET_DEVICE_RE = re.compile(r"^\s*set_device\s+(\S+)", re.MULTILINE)
SET_OPTION_RE = re.compile(
    r"^\s*set_option\s+(-\S+)\s+(\S+)\s*$", re.MULTILINE
)


def as_bool(value: object) -> str:
    return "1" if value is True else "0"


def as_text(value: object) -> str:
    return str(value)


def synthesis_tool(value: object) -> str:
    if value != "GowinSyn":
        raise ValueError(f"unknown synthesis tool value: {value!r}")
    return "gowinsynthesis"


def verilog_standard(value: object) -> str:
    return {"Vlg_Std_Sysv2017": "sysv2017"}[str(value)]


def vhdl_standard(value: object) -> str:
    return {"VHDL_Std_2008": "vhd2008"}[str(value)]


def bit_format(value: object) -> str:
    return {"binary": "bin", "text": "txt"}[str(value)]


def loading_rate(value: object) -> str:
    # Gowin expects the same divider formula stored by the GUI.
    return {"210/2": "210/2"}[str(value)]


def unused_pin(value: object) -> str:
    return {"As_input_tri_stated_with_pull_up": "default"}[str(value)]


# JSON key, Tcl option, value conversion. This covers every project setting
# that is material to synthesis, PnR, pin muxing, or the emitted bitstream and
# has a stable Gowin Tcl spelling.
OPTION_PARITY = (
    ("OUTPUT_BASE_NAME", "-output_base_name", as_text),
    ("Synthesize_tool", "-synthesis_tool", synthesis_tool),
    ("TopModule", "-top_module", as_text),
    ("Verilog_Standard", "-verilog_std", verilog_standard),
    ("VHDL_Standard", "-vhdl_std", vhdl_standard),
    ("Ram_RW_Check", "-rw_check_on_ram", as_bool),
    ("Clock_Route_Order", "-clock_route_order", as_text),
    ("Run_Timing_Driven", "-timing_driven", as_bool),
    ("Promote_Physical_Constraint_Warning_to_Error", "-cst_warn_to_error", as_bool),
    ("Place_Option", "-place_option", as_text),
    ("Route_Option", "-route_option", as_text),
    ("PlaceInRegToIob", "-ireg_in_iob", as_bool),
    ("PlaceOutRegToIob", "-oreg_in_iob", as_bool),
    ("PlaceIoRegToIob", "-ioreg_in_iob", as_bool),
    ("Replicate_Resources", "-replicate_resources", as_bool),
    ("Route_Maxfan", "-route_maxfan", as_text),
    ("Correct_Hold_Violation", "-correct_hold_violation", as_bool),
    ("SSPI", "-use_sspi_as_gpio", as_bool),
    ("MSPI", "-use_mspi_as_gpio", as_bool),
    ("I2C", "-use_i2c_as_gpio", as_bool),
    ("CPU", "-use_cpu_as_gpio", as_bool),
    ("FORMAT", "-bit_format", bit_format),
    ("CRC_CHECK", "-bit_crc_check", as_bool),
    ("COMPRESS", "-bit_compress", as_bool),
    ("SECURITY_BIT", "-bit_security", as_bool),
    ("PRINT_BSRAM_VALUE", "-bit_incl_bsram_init", as_bool),
    ("BACKGROUND_PROGRAMMING", "-bg_programming", as_text),
    ("Multi_Boot", "-multi_boot", as_bool),
    ("SECURE_MODE", "-secure_mode", as_bool),
    ("DOWNLOAD_SPEED", "-loading_rate", loading_rate),
    ("PROGRAM_DONE_BYPASS", "-program_done_bypass", as_bool),
    ("POWER_ON_RESET_MONITOR", "-power_on_reset_monitor", as_bool),
    ("turn_off_bg", "-turn_off_bg", as_bool),
    ("WAKE_UP", "-wakeup_mode", as_text),
    ("USERCODE", "-user_code", as_text),
    ("Unused_Pin", "-unused_pin", unused_pin),
)


def fail(message: str) -> None:
    print(f"ERROR: {message}", file=sys.stderr)


def main() -> int:
    project = ElementTree.parse(GPRJ_PATH).getroot()
    tcl = TCL_PATH.read_text()
    legacy_tcl = LEGACY_TCL_PATH.read_text()
    config = json.loads(CONFIG_PATH.read_text())
    errors = 0

    enabled_files = [
        (
            node.attrib["type"][len("file.") :]
            if node.attrib["type"].startswith("file.")
            else node.attrib["type"],
            node.attrib["path"],
        )
        for node in project.findall("./FileList/File")
        if node.attrib.get("enable") == "1"
    ]
    tcl_files = ADD_FILE_RE.findall(tcl)
    if enabled_files != tcl_files:
        fail("enabled evt1_x2.gprj files and Tcl add_file commands differ")
        expected = [f"{kind} {path}\n" for kind, path in enabled_files]
        actual = [f"{kind} {path}\n" for kind, path in tcl_files]
        sys.stderr.writelines(
            difflib.unified_diff(actual, expected, fromfile="Tcl", tofile="gprj")
        )
        errors += 1

    missing = [path for _, path in enabled_files if not (PROJECT_DIR / path).is_file()]
    if missing:
        fail("enabled project files do not exist: " + ", ".join(missing))
        errors += 1

    device_node = project.find("./Device")
    device_match = SET_DEVICE_RE.search(tcl)
    if device_node is None or device_match is None:
        fail("could not find both gprj Device and Tcl set_device")
        errors += 1
    elif device_node.attrib["pn"] != device_match.group(1):
        fail(
            f"device mismatch: Tcl has {device_match.group(1)!r}, "
            f"gprj has {device_node.attrib['pn']!r}"
        )
        errors += 1

    option_pairs = SET_OPTION_RE.findall(tcl)
    if len(option_pairs) != len(dict(option_pairs)):
        fail("headless Tcl contains duplicate set_option entries")
        errors += 1
    tcl_options = dict(option_pairs)
    for config_key, tcl_option, convert in OPTION_PARITY:
        expected = convert(config[config_key])
        actual = tcl_options.get(tcl_option)
        if actual != expected:
            fail(
                f"option mismatch for {config_key}: {tcl_option} is {actual!r}, "
                f"process config requires {expected!r}"
            )
            errors += 1

    gui_option_nodes = project.findall("./Options/Option")
    gui_options = {
        node.attrib["name"]: node.attrib["value"] for node in gui_option_nodes
    }
    if len(gui_option_nodes) != len(gui_options):
        fail("evt1_x2.gprj contains duplicate Option names")
        errors += 1
    for option_name, expected in gui_options.items():
        actual = tcl_options.get(f"-{option_name}")
        if actual != expected:
            fail(
                f"GUI/headless option mismatch for {option_name}: "
                f"gprj has {expected!r}, Tcl has {actual!r}"
            )
            errors += 1

    legacy_source = re.findall(
        r"^\s*source\s+\[file join \$script_dir "
        r"build_evt1_x2_headless\.tcl\]\s*$",
        legacy_tcl,
        re.MULTILINE,
    )
    if len(legacy_source) != 1:
        fail("legacy build Tcl must source the canonical headless Tcl exactly once")
        errors += 1
    if re.search(
        r"^\s*(?:add_file|set_device|set_option|run\s+all|source\s+build\.tcl)\b",
        legacy_tcl,
        re.MULTILINE,
    ):
        fail("legacy build Tcl must not carry an independent build configuration")
        errors += 1

    if re.search(r"^\s*open_project\b", tcl, re.MULTILINE):
        fail("headless Tcl must not depend on open_project")
        errors += 1
    if len(re.findall(r"^\s*run\s+all\s*$", tcl, re.MULTILINE)) != 1:
        fail("headless Tcl must contain exactly one `run all`")
        errors += 1

    if errors:
        return 1
    print(
        f"PASS: {len(enabled_files)} enabled files, device, and "
        f"{len(OPTION_PARITY)} build options and the legacy shim match"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
