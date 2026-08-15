#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "$script_dir/.." && pwd)"
vm_name="${GOWIN_VM_NAME:-gowin-build}"
focal_root="${GOWIN_FOCAL_ROOT:-/opt/gowin-focal}"
chroot_repo="${GOWIN_CHROOT_REPO:-/home/gowin/work/chromatic-vendor-usb-rx-v18.8}"
chroot_install="${GOWIN_CHROOT_INSTALL:-/home/gowin/tools/Gowin_V1.9.12.02}"
chroot_license="${GOWIN_CHROOT_LICENSE:-/home/gowin/license/gowin_license.lic}"
chroot_pnr_dir="$chroot_repo/esp32t/impl/pnr"
chroot_artifact="$chroot_repo/esp32t/impl/pnr/evt1_x2.fs"
chroot_build_marker="$chroot_repo/esp32t/impl/pnr/.usb-rx-build-start"
outer_runner="$focal_root$chroot_repo/tools/gowin_focal_runner.sh"
report_files=(
  evt1_x2.log
  evt1_x2.pin.html
  evt1_x2.power.html
  evt1_x2.rpt.html
  evt1_x2.rpt.txt
  evt1_x2.timing_paths
  evt1_x2_tr_content.html
)

usage() {
  code="${1:-0}"
  cat <<'EOF'
Usage: tools/run_gowin_isolated.sh COMMAND [ARG]

Commands:
  status                 Verify VM, chroot, fixed MAC, and offline build net.
  sync-source            Refresh the chroot's one-way source snapshot.
  check-source           Verify the headless Tcl against the Gowin project.
  stage-license FILE     Stream a license into the chroot with mode 0400.
  build                  Run Gowin Standard 1.9.12.02 with a local license.
  build-floating         Build using the public Sipeed floating-license server.
  fetch OUTPUT.fs        Stream out the bitstream and verify its SHA-256.
  fetch-reports DIR      Stream PnR/timing reports into a new directory.
  flash-sram INPUT.fs    Load a bitstream reversibly with openFPGALoader.
  shell                  Open the networked outer guest for vendor download.

Optional environment variables:
  GOWIN_VM_NAME          OrbStack machine name (default: gowin-build)
  GOWIN_FOCAL_ROOT       Outer path to the Ubuntu 20.04 root
  GOWIN_CHROOT_REPO      Source path as seen inside the chroot
  GOWIN_CHROOT_INSTALL   Gowin install path as seen inside the chroot
  GOWIN_CHROOT_LICENSE   License path as seen inside the chroot
EOF
  exit "$code"
}

require_orb() {
  if ! command -v orb >/dev/null 2>&1; then
    printf 'error: OrbStack CLI `orb` is not installed\n' >&2
    exit 1
  fi
  orb info "$vm_name" >/dev/null
}

validate_chroot_repo() {
  if [[ ! "$chroot_repo" =~ ^/home/gowin/work/[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
    printf 'error: GOWIN_CHROOT_REPO must be one direct, normalized child of /home/gowin/work: %s\n' \
      "$chroot_repo" >&2
    exit 1
  fi
}

validate_orb_isolation() {
  python3 -c '
import json
import sys

info = json.load(sys.stdin)
config = info.get("record", {}).get("config", {})
expected = {
    "isolated": True,
    "isolate_network": True,
    "forward_ssh_agent": False,
}
wrong = [
    f"{key}={config.get(key)!r} (expected {value!r})"
    for key, value in expected.items()
    if config.get(key) is not value
]
if wrong:
    print("error: unsafe OrbStack configuration: " + ", ".join(wrong), file=sys.stderr)
    raise SystemExit(1)
print("orb_isolation=verified")
'
}

verify_outer_boundaries() {
  validate_chroot_repo
  orb -m "$vm_name" env \
    "GOWIN_FOCAL_ROOT=$focal_root" \
    "GOWIN_OUTER_RUNNER=$outer_runner" \
    bash -lc '
      set -euo pipefail
      test ! -e /mnt/mac
      test -z "${SSH_AUTH_SOCK:-}"
      test ! -e /dev/bus/usb
      test -x "$GOWIN_FOCAL_ROOT/bin/bash"
      test -x "$GOWIN_OUTER_RUNNER"
    '
}

require_isolated_builder() {
  local info_json
  require_orb
  info_json="$(orb info "$vm_name" -f json)"
  printf '%s\n' "$info_json" | validate_orb_isolation
  verify_outer_boundaries
}

host_sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

run_focal() {
  validate_chroot_repo
  orb -m "$vm_name" sudo env "GOWIN_FOCAL_ROOT=$focal_root" \
    "$outer_runner" "$@"
}

run_focal_networked() {
  validate_chroot_repo
  orb -m "$vm_name" sudo env \
    "GOWIN_FOCAL_ROOT=$focal_root" \
    GOWIN_NETWORK_MODE=public-license \
    "$outer_runner" "$@"
}

prepare_build_outputs() {
  run_focal bash -lc '
    set -euo pipefail
    pnr_dir="$1"
    artifact="$2"
    marker="$3"
    shift 3
    mkdir -p "$pnr_dir"
    rm -f -- "$artifact" "$marker"
    for report in "$@"; do
      rm -f -- "$pnr_dir/$report"
    done
    : >"$marker"
  ' bash "$chroot_pnr_dir" "$chroot_artifact" "$chroot_build_marker" \
    "${report_files[@]}"
}

validate_build_outputs() {
  run_focal bash -lc '
    set -euo pipefail
    pnr_dir="$1"
    artifact="$2"
    marker="$3"
    shift 3

    test -s "$artifact"
    test "$artifact" -nt "$marker"
    for report in "$@"; do
      report_path="$pnr_dir/$report"
      test -s "$report_path"
      test "$report_path" -nt "$marker"
    done

    log="$pnr_dir/evt1_x2.log"
    text_report="$pnr_dir/evt1_x2.rpt.txt"
    grep -Fq "Placement and routing completed" "$log"
    grep -Fq "Bitstream generation completed" "$log"
    grep -Fq "<Part Number>: GW5A-EV25UG256CC1/I0" "$text_report"

    failure_pattern="^[[:space:]]*(ERROR|FATAL)([[:space:]]|\\(|:)|[1-9][0-9]*[[:space:]]+(errors?|unrouted([[:space:]]+nets?)?)|unrouted([[:space:]]+nets?)?[[:space:]]*[:=][[:space:]]*[1-9][0-9]*"
    if grep -Eiq "$failure_pattern" "$log" "$text_report"; then
      printf "error: PnR output reports an error or unrouted net\n" >&2
      grep -Ein "$failure_pattern" "$log" "$text_report" >&2 || true
      exit 1
    fi

    printf "pnr_status=fresh-success\n"
    sha256sum "$artifact"
  ' bash "$chroot_pnr_dir" "$chroot_artifact" "$chroot_build_marker" \
    "${report_files[@]}"
}

command_name="${1:-}"
case "$command_name" in
  status)
    require_orb
    info_json="$(orb info "$vm_name" -f json)"
    printf '%s\n' "$info_json"
    printf '%s\n' "$info_json" | validate_orb_isolation
    verify_outer_boundaries
    printf "host_mount=disabled\nssh_agent=disabled\nusb=disabled\n"
    run_focal bash -lc '
      set -euo pipefail
      source /etc/os-release
      printf "build_os=%s %s\n" "$NAME" "$VERSION_ID"
      printf "build_arch=%s\n" "$(uname -m)"
      printf "license_mac=%s\n" "$(cat /sys/class/net/eth0/address)"
      test "$(cat /sys/class/net/eth0/address)" = "02:47:4f:57:49:4e"
      test "$(wc -l </proc/net/route)" -eq 1
      test ! -e /mnt/mac
      test ! -e /dev/bus/usb
      test -f "$1/esp32t/build_evt1_x2_headless.tcl"
      printf "build_network=offline\nsource=present\n"
    ' bash "$chroot_repo"
    ;;
  sync-source)
    require_orb
    validate_chroot_repo
    git -C "$repo_root" diff --check
    target="$focal_root$chroot_repo"
    orb -m "$vm_name" sudo bash -lc '
      set -euo pipefail
      work_root="$1"
      target="$2"
      install -d -m 755 "$work_root"
      work_root_real="$(readlink -f -- "$work_root")"
      target_parent_real="$(readlink -f -- "$(dirname -- "$target")")"
      test "$target_parent_real" = "$work_root_real" || {
        printf "error: source target escaped work root: %s\n" "$target" >&2
        exit 1
      }
      test ! -L "$target" || {
        printf "error: refusing symlink source target: %s\n" "$target" >&2
        exit 1
      }
      if mountpoint -q "$target"; then
        printf "error: refusing mounted source target: %s\n" "$target" >&2
        exit 1
      fi
      install -d -o 501 -g 501 -m 755 "$target"
      target_real="$(readlink -f -- "$target")"
      expected_target="$work_root_real/$(basename -- "$target")"
      test "$target_real" = "$expected_target" || {
        printf "error: unexpected canonical source target: %s\n" "$target_real" >&2
        exit 1
      }
      find "$target_real" -mindepth 1 -delete
    ' bash "$focal_root/home/gowin/work" "$target"
    tar --no-xattrs --no-mac-metadata \
      --exclude=.git \
      --exclude=.build \
      --exclude=.ruff_cache \
      --exclude='**/__pycache__' \
      --exclude=esp32t/src/Gameboy_MiSTer/releases \
      --exclude=esp32t/impl/gwsynthesis \
      --exclude=esp32t/impl/pnr \
      -C "$repo_root" -cf - . \
      | orb -m "$vm_name" sudo -u '#501' \
          tar --no-same-owner -C "$target" -xf -
    run_focal bash -lc '
      set -euo pipefail
      cd "$1"
      python3 tests/check_gowin_headless_tcl.py
      test -x tools/gowin_focal_runner.sh
    ' bash "$chroot_repo"
    ;;
  check-source)
    require_orb
    run_focal bash -lc '
      set -euo pipefail
      cd "$1"
      python3 tests/check_gowin_headless_tcl.py
    ' bash "$chroot_repo"
    ;;
  stage-license)
    require_isolated_builder
    license_input="${2:-}"
    [[ -n "$license_input" ]] || usage 2
    if [[ ! -s "$license_input" ]]; then
      printf 'error: license file is missing or empty: %s\n' "$license_input" >&2
      exit 1
    fi
    outer_license="$focal_root$chroot_license"
    if orb -m "$vm_name" sudo test -e "$outer_license"; then
      printf 'error: refusing to overwrite existing guest license: %s\n' \
        "$chroot_license" >&2
      exit 1
    fi
    host_hash="$(host_sha256 "$license_input")"
    orb -m "$vm_name" sudo bash -lc '
      set -euo pipefail
      license_path="$1"
      install -d -o 501 -g 501 -m 700 "$(dirname "$license_path")"
      umask 077
      dd of="$license_path" status=none
      chown 501:501 "$license_path"
      chmod 400 "$license_path"
    ' bash "$outer_license" <"$license_input"
    guest_hash="$(orb -m "$vm_name" sudo sha256sum "$outer_license" | awk '{print $1}')"
    if [[ "$host_hash" != "$guest_hash" ]]; then
      printf 'error: staged license hash does not match input\n' >&2
      exit 1
    fi
    printf 'license staged: sha256=%s\n' "$guest_hash"
    ;;
  build)
    require_isolated_builder
    outer_shell="$focal_root$chroot_install/IDE/bin/gw_sh"
    outer_license="$focal_root$chroot_license"
    outer_license_ini="$focal_root$chroot_install/IDE/bin/gwlicense.ini"
    outer_license_template="$focal_root$chroot_repo/tools/gwlicense.ini"
    orb -m "$vm_name" sudo env \
      "GOWIN_SHELL=$outer_shell" \
      "GOWIN_LICENSE=$outer_license" \
      "GOWIN_LICENSE_INI=$outer_license_ini" \
      "GOWIN_LICENSE_TEMPLATE=$outer_license_template" \
      bash -lc '
        set -euo pipefail
        test -x "$GOWIN_SHELL" || {
          printf "error: expected executable is missing: %s\n" "$GOWIN_SHELL" >&2
          exit 1
        }
        test -s "$GOWIN_LICENSE" || {
          printf "error: expected license is missing: %s\n" "$GOWIN_LICENSE" >&2
          exit 1
        }
        file "$GOWIN_SHELL"
        if readelf -h "$GOWIN_SHELL" >/dev/null 2>&1; then
          readelf -d "$GOWIN_SHELL" | grep NEEDED || true
        fi
        install -o 501 -g 501 -m 644 \
          "$GOWIN_LICENSE_TEMPLATE" "$GOWIN_LICENSE_INI"
      '
    prepare_build_outputs
    run_focal "$chroot_install/IDE/bin/gw_sh" \
      "$chroot_repo/esp32t/build_evt1_x2_headless.tcl"
    validate_build_outputs
    ;;
  build-floating)
    require_isolated_builder
    outer_shell="$focal_root$chroot_install/IDE/bin/gw_sh"
    outer_license_ini="$focal_root$chroot_install/IDE/bin/gwlicense.ini"
    outer_license_template="$focal_root$chroot_repo/tools/gwlicense-floating.ini"
    orb -m "$vm_name" sudo env \
      "GOWIN_SHELL=$outer_shell" \
      "GOWIN_LICENSE_INI=$outer_license_ini" \
      "GOWIN_LICENSE_TEMPLATE=$outer_license_template" \
      bash -lc '
        set -euo pipefail
        test -x "$GOWIN_SHELL" || {
          printf "error: expected executable is missing: %s\n" "$GOWIN_SHELL" >&2
          exit 1
        }
        test -s "$GOWIN_LICENSE_TEMPLATE"
        file "$GOWIN_SHELL"
        install -o 501 -g 501 -m 644 \
          "$GOWIN_LICENSE_TEMPLATE" "$GOWIN_LICENSE_INI"
      '
    prepare_build_outputs
    run_focal_networked "$chroot_install/IDE/bin/gw_sh" \
      "$chroot_repo/esp32t/build_evt1_x2_headless.tcl"
    validate_build_outputs
    ;;
  flash-sram)
    bitstream="${2:-}"
    [[ -n "$bitstream" ]] || usage 2
    if [[ ! -s "$bitstream" ]]; then
      printf 'error: bitstream is missing or empty: %s\n' "$bitstream" >&2
      exit 1
    fi
    if ! command -v openFPGALoader >/dev/null 2>&1; then
      printf 'error: openFPGALoader is not installed on macOS\n' >&2
      exit 1
    fi
    printf 'SRAM-only load; a power cycle restores persistent firmware.\n'
    printf 'sha256=%s\n' "$(host_sha256 "$bitstream")"
    openFPGALoader --detect --cable gwu2x
    openFPGALoader --write-sram --cable gwu2x "$bitstream"
    ;;
  fetch)
    require_orb
    output_path="${2:-}"
    [[ -n "$output_path" ]] || usage 2
    if [[ -e "$output_path" ]]; then
      printf 'error: refusing to overwrite existing path: %s\n' "$output_path" >&2
      exit 1
    fi
    mkdir -p "$(dirname "$output_path")"
    outer_artifact="$focal_root$chroot_artifact"
    guest_hash="$(orb -m "$vm_name" sudo sha256sum "$outer_artifact" | awk '{print $1}')"
    orb -m "$vm_name" sudo dd if="$outer_artifact" status=none >"$output_path"
    host_hash="$(host_sha256 "$output_path")"
    if [[ "$host_hash" != "$guest_hash" ]]; then
      printf 'error: copied artifact hash does not match guest artifact\n' >&2
      exit 1
    fi
    printf '%s  %s\n' "$host_hash" "$output_path"
    ;;
  fetch-reports)
    require_orb
    output_path="${2:-}"
    [[ -n "$output_path" ]] || usage 2
    if [[ -e "$output_path" ]]; then
      printf 'error: refusing to overwrite existing path: %s\n' "$output_path" >&2
      exit 1
    fi
    output_parent="$(dirname "$output_path")"
    mkdir -p "$output_parent"
    staging_dir="$(mktemp -d "$output_parent/.gowin-reports.XXXXXX")"
    cleanup_reports() {
      if [[ -d "$staging_dir" ]]; then
        find "$staging_dir" -mindepth 1 -delete
        rmdir "$staging_dir"
      fi
    }
    trap cleanup_reports EXIT

    outer_pnr_dir="$focal_root$chroot_pnr_dir"
    guest_manifest="$(
      orb -m "$vm_name" sudo bash -lc '
        set -euo pipefail
        report_dir="$1"
        shift
        cd "$report_dir"
        for report in "$@"; do
          test -f "$report"
          test ! -L "$report"
          test -s "$report"
        done
        sha256sum "$@"
      ' bash "$outer_pnr_dir" "${report_files[@]}"
    )"
    orb -m "$vm_name" sudo tar -C "$outer_pnr_dir" -cf - -- \
      "${report_files[@]}" | tar -C "$staging_dir" -xf -

    while read -r guest_hash report; do
      host_hash="$(host_sha256 "$staging_dir/$report")"
      if [[ "$host_hash" != "$guest_hash" ]]; then
        printf 'error: copied report hash does not match guest: %s\n' "$report" >&2
        exit 1
      fi
    done <<<"$guest_manifest"

    mv "$staging_dir" "$output_path"
    staging_dir=""
    trap - EXIT
    printf '%s\n' "$guest_manifest"
    printf 'reports copied to %s\n' "$output_path"
    ;;
  shell)
    require_orb
    orb -m "$vm_name"
    ;;
  -h|--help|help)
    usage 0
    ;;
  *)
    usage 2
    ;;
esac
