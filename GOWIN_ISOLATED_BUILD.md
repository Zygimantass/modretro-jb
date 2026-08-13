# Isolated Gowin build

The prepared builder is an isolated OrbStack x86-64 machine named
`gowin-build`. It has no macOS filesystem mount, forwarded SSH agent, or USB
access. Compilation runs inside an Ubuntu 20.04 chroot; programming stays on
macOS and uses openFPGALoader.

OrbStack machines share a Linux kernel, so this setup limits host exposure but
is not a malware-analysis sandbox. Only run a package obtained directly from
Gowin and verify the vendor-published checksum before execution. Do not add a
host directory mount or USB passthrough.

## Installed state

- Outer machine: isolated amd64 Ubuntu, `gowin-build`
- Build root: `/opt/gowin-focal` (Ubuntu Base 20.04.5)
- Gowin: full/Standard V1.9.12.02 Linux x64
- Install path in the chroot: `/home/gowin/tools/Gowin_V1.9.12.02`
- Target: `GW5A-EV25UG256CC1/I0`
- Official archive URL:
  `https://cdn.gowinsemi.com.cn/Gowin_V1.9.12.02_linux.tar.gz`
- Archive size: `954201004` bytes
- Gowin-published MD5: `06035155ad09a1c34d7c95a37631fade`
- Locally recorded SHA-256:
  `1b6472eb2974eaed05b86f8209c2f746149b0349a8693bdfc4c927fa5ea5889c`

The repository originally pinned V1.9.9.03, but its archived full Standard
package is no longer publicly available and the Education package omits the
Chromatic's UG256C device. This branch instead uses the known Gowin 1.9.12+
Chromatic compatibility changes from
[commit 4dbaf77](https://github.com/t-chamb/chromatic_fpga/commit/4dbaf7743a63e8b078bec14a89016ec593eb1790).

## License modes

The fastest prepared path uses the community-operated Sipeed floating-license
server configured in `tools/gwlicense-floating.ini`. It requires Internet
access from the otherwise host-isolated builder:

```sh
tools/run_gowin_isolated.sh build-floating
```

The server can be temporarily unavailable. A retry is safe. This service is
not operated by Gowin or this repository; use it only if its terms are
acceptable to you.

For a Gowin-issued node-locked license, apply at
<https://www.gowinsemi.com/en/support/license/> and use the fixed build MAC
`02-47-4F-57-49-4E`. Stage the resulting file and build without network routes:

```sh
tools/run_gowin_isolated.sh stage-license /path/to/gowin.lic
tools/run_gowin_isolated.sh build
```

## Rebuild and retrieve

Check isolation, copy the current branch into the chroot, validate project/Tcl
parity, build, and retrieve the bitstream:

```sh
tools/run_gowin_isolated.sh status
tools/run_gowin_isolated.sh sync-source
tools/run_gowin_isolated.sh check-source
tests/run_usb_cdc_rx_bridge.sh
tools/run_gowin_isolated.sh build-floating
tools/run_gowin_isolated.sh fetch .build/vendor-usb-rx/evt1_x2.fs
tools/run_gowin_isolated.sh fetch-reports .build/vendor-usb-rx/reports
```

`sync-source` excludes `.git`, `.build`, and previous Gowin output. `fetch` and
`fetch-reports` stream only the requested outputs through OrbStack's command
channel and compare guest and host SHA-256 values; they do not enable a shared
folder. A build removes the prior bitstream and seven review reports first,
then requires fresh PnR and bitstream completion with no explicit Gowin error
or nonzero-unrouted-net report.

Load it into volatile SRAM after reviewing the generated PnR/timing reports:

```sh
tools/run_gowin_isolated.sh flash-sram .build/vendor-usb-rx/evt1_x2.fs
```

Power-cycling restores the persistent factory firmware. Persistent programming
is intentionally not wrapped by these tools.
