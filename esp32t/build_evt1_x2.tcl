# Compatibility entry point. The headless file is the canonical source list
# and build configuration; keep this shim so existing commands do not use the
# retired build.tcl source list.
set script_dir [file dirname [file normalize [info script]]]
source [file join $script_dir build_evt1_x2_headless.tcl]
