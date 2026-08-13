#!/usr/bin/env bash

set -euo pipefail

focal_root="${GOWIN_FOCAL_ROOT:-/opt/gowin-focal}"
fixed_mac="02:47:4f:57:49:4e"
network_mode="${GOWIN_NETWORK_MODE:-offline}"

if [[ "$(id -u)" -ne 0 ]]; then
  printf 'error: this runner must be invoked through sudo in the guest\n' >&2
  exit 1
fi
if [[ ! -x "$focal_root/bin/bash" ]]; then
  printf 'error: Ubuntu 20.04 root is missing: %s\n' "$focal_root" >&2
  exit 1
fi
if [[ "$#" -eq 0 ]]; then
  printf 'error: no chroot command was supplied\n' >&2
  exit 2
fi

case "$network_mode" in
  offline)
    unshare_network=(--net)
    ;;
  public-license)
    # The OrbStack machine itself is isolated from macOS and peer machines.
    # Keep its Internet route only for the public floating-license build.
    unshare_network=()
    ;;
  *)
    printf 'error: unsupported GOWIN_NETWORK_MODE: %s\n' "$network_mode" >&2
    exit 2
    ;;
esac

# Gowin gets a fresh mount/network namespace, a deterministic license-facing
# interface, and no routes. Mounts are deliberately limited to proc, a fresh
# read-only sysfs, and the already USB-less OrbStack guest's /dev.
exec unshare "${unshare_network[@]}" --mount --pid --fork --kill-child \
  bash -euo pipefail -c '
    focal_root="$1"
    fixed_mac="$2"
    network_mode="$3"
    shift 3

    mount --make-rprivate /
    if [[ "$network_mode" == offline ]]; then
      ip link set lo up
      ip link add eth0 address "$fixed_mac" type veth peer name sink0
      ip link set sink0 up
      ip link set eth0 up
      ip addr add 192.0.2.1/32 dev eth0
      test -z "$(ip route show)"
    fi

    mount -t proc -o nosuid,nodev,noexec proc "$focal_root/proc"
    mount -t sysfs -o ro,nosuid,nodev,noexec sysfs "$focal_root/sys"
    mount --rbind /dev "$focal_root/dev"
    mount --make-rslave "$focal_root/dev"

    exec chroot --userspec=501:501 "$focal_root" \
      /usr/bin/env -i \
        HOME=/home/gowin \
        USER=gowin \
        LOGNAME=gowin \
        LANG=en_US.UTF-8 \
        LC_ALL=en_US.UTF-8 \
        TZ=UTC \
        QT_QPA_PLATFORM=offscreen \
        PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
        "$@"
  ' gowin-focal "$focal_root" "$fixed_mac" "$network_mode" "$@"
