# OpenWrt 25.12.6 r33311-981c978eff for the Hanbit Electronics / LG U+ CAPL-6000

Board support for the LG U+ "CAPL-6000" router (Hanbit Electronics, AR7241 +
AR9287, 16 MB SPI flash, 64 MB RAM, 1 WAN + 4 LAN, 1 USB) on OpenWrt 25.12.6 r33311-981c978eff,
forward-ported from the 19.07.3 port at
<https://github.com/koreapyj/openwrt-capl6000>.

The point of the port is `uspot` (the Router+ captive portal), which needs
OpenWrt 23.05 or newer. This tree builds it on 25.12.6 r33311-981c978eff.

What is in here:

| File | Purpose |
| --- | --- |
| `0001-ath79-add-hanbit-capl-6000-support.patch` | DTS, image recipe, board.d network entry, ath9k caldata entry, HBE mtdsplit driver, kernel config, device definition. Applies to tag `v25.12.6`. |
| `mkhbeimage.py` | Host tool that wraps kernel (and rootfs) in the HBE container the LG bootloader expects. Reimplementation; see below. |
| `capl6000-seed.config` | Build config: device profile, initramfs + squashfs images, luci, luci-ssl, uspot, uspot-www, dnsmasq-full, USB storage. |
| `.github/workflows/build.yml` | Builds everything on a GitHub runner and uploads the images as artifacts. |
| `docs/root-password.md` | Where the root password on a shipped unit comes from, why no unit gets a per-unit one today, and how to audit which units still have the image default. Read it before answering that question from memory. |

## Build

Local (Linux, ~10 GB free, 2 GB+ RAM, needs the usual OpenWrt build deps):

```sh
git clone --depth 1 --branch v25.12.6 https://github.com/openwrt/openwrt.git openwrt
cd openwrt
git apply ../0001-ath79-add-hanbit-capl-6000-support.patch
install -m 0755 ../mkhbeimage.py scripts/mkhbeimage.py
./scripts/feeds update -a && ./scripts/feeds install -a
cat ../capl6000-seed.config >> .config
make defconfig
make -j$(nproc) download
make -j$(nproc)
```

The build copies the four images out of `bin/targets/ath79/generic/` under
names that say which bootloader each one is for, and writes the same list to
`artifacts.txt` beside them:

* `capl-6000-lg-bootloader-initramfs.bin`
* `capl-6000-lg-bootloader-sysupgrade.bin`
* `capl-6000-breed-bootloader-initramfs.bin`
* `capl-6000-breed-bootloader-sysupgrade.bin`

Which file is for what, and they are not interchangeable:

* **Vendor web UI / vendor bootloader**: the `capl-6000-lg-bootloader-` pair. Both carry the 256-byte HBE header, and the kernel's
  `mtdsplit_hanbit` parser needs it to find the rootfs at `rootfs_ofs`.
* **Breed**: the `capl-6000-breed-bootloader-` pair. The same kernel and rootfs with no HBE header and the firmware partition
  bound to `denx,uimage`, so the stock ath79 splitters find the uImage at the partition start and the squashfs by magic after
  it. A vendor image flashed from Breed, or a Breed image flashed from the vendor page, boots a kernel with no root.

All four must fit the 15232 KiB `firmware` partition (`0xee0000` at `0x050000`).

## The HBE container

The vendor firmware, and therefore the LG bootloader, expects a 256-byte
big-endian header in front of the kernel. The original `mkhbeimage` tool used
by the 19.07 port was never published, so it is reimplemented here from two
sources: `mtdsplit_hanbit.c` (which defines the fields the kernel reads) and
the images built with the original tool that were published in the 19.07
repository's releases (used as ground truth for every other field).

```
off  size  field
0x00   4   magic              0x13972174
0x04   4   kernel_ofs         always 0x100 (the kernel parser rejects anything else)
0x08   4   rootfs_ofs         offset of the squashfs, 0 when there is no rootfs
0x0c   1   version_major
0x0d   1   version_minor
0x0e   1   version_build
0x0f   1   version_revision
0x10   4   created_at         build time, unix epoch
0x14   4   kernel_len         length of the kernel region, 64 KiB aligned
0x18   4   usrfs_ofs          unused, 0
0x1c   4   fw_length          kernel_ofs + kernel_len
0x20   4   fw_crc32           CRC-32 (zlib/IEEE) of bytes [0x100, fw_length)
0x24   4   unk1               0
0x28   8   unk2               0
0x30  64   fw_name            output file name, NUL terminated, 0xff padded
0x70  48   hw_name            "CAPL-6000", NUL terminated, 0xff padded
0xa0   8   unk3               0
0xa8  32   unk4               0
0xc8  56   unk5               0xff
```

The kernel is padded with `0xff` so the kernel region ends on a 64 KiB
boundary, and the rootfs follows immediately, so `rootfs_ofs` is always
erase-block aligned. `fw_length` stops at the end of the kernel region: that
is the range the bootloader checksums, and the rootfs is described only by
`rootfs_ofs`, which is what `mtdsplit_hanbit.c` needs.

Validation: feeding the kernel of the published 19.07 initramfs image back
through `mkhbeimage.py` reproduces that image byte for byte
(`mkhbeimage.py verify` also re-checks magic, `kernel_ofs`, `fw_length`,
CRC-32, the uImage magic and the squashfs magic at `rootfs_ofs`).

Note: the 19.07 port left `rootfs_ofs` at 0 in its sysupgrade images even
though it appended a rootfs at `0x200000`. That makes the in-kernel parser
bail out, so the rootfs partition is never found. This port writes
`rootfs_ofs` correctly.

## Flashing

The device has two 7616 KiB firmware slots (`0x770000` each, at
`0x050000` and `0x7c0000`); the bootloader picks the slot whose header magic
and CRC-32 check out and falls back to the other one. OpenWrt is built as a
single 15232 KiB image and takes over both slots.

1. Log in to the vendor web UI, open the firmware upgrade page and upload
   `capl-6000-lg-bootloader-initramfs.bin`. (On the vendor page the upload form may be
   hidden behind an iframe; the 19.07 project's README has a snippet that
   injects a form posting to `upgrade.cgi`.)
2. The device reboots into the initramfs: SSH to `192.168.1.1` (root, no
   password).
3. `sysupgrade -n /tmp/capl-6000-lg-bootloader-sysupgrade.bin`
   (copy it over with `scp`, or `wget` it and pipe to `mtd`), then `reboot`.
4. Set a root password with `passwd`.

## Brick risk

* A wrong or truncated image in **both** slots means the device does not boot
  and there is no software recovery path: UART is the only way back.
* The vendor web upgrade writes to the inactive slot, so a rejected image
  normally just falls back to the old firmware. `sysupgrade` writes over the
  live firmware partition, so a power cut during that write can leave both
  slots bad.
* UART recovery: 3.3 V USB-TTL adapter on the board's serial pads (pins 3 =
  TXD, 9 = RXD, 11 = GND, 115200 8N1), interrupt U-Boot, then `tftpboot` the
  initramfs image into RAM and boot it with `bootm`, from which `sysupgrade`
  can rewrite flash. Nothing here has been verified on hardware by this
  repository; treat it as a starting point.
* Keep a copy of the vendor firmware and the `art` partition before
  overwriting anything; `art` holds the MAC addresses and the wifi
  calibration data.

## Per-client speed limits (ratelimit, vendored)

uspot does not shape traffic itself. Its README says per-client bandwidth
restriction works "in conjunction with ratelimit", the separate package by the
same author. The openwrt-25.12 feed carries it at the commit pinned below, and
it is vendored here anyway, so the build stays pinned to that commit and the
local rewrite of the daemon's `??=` uses travels with it:

    upstream:   https://github.com/f00b4r0/ratelimit  (branch next)
    commit:     125fff7fab6b0f58a17fe1eb1d0a9622d457f6b1  (2025-06-15)
    local path: package/ratelimit/   (see package/ratelimit/VENDOR.md)

`build.sh` copies `package/ratelimit` into the OpenWrt tree before
`scripts/feeds install`, and `capl6000-seed.config` selects it, so the image
ships `/usr/sbin/ratelimit`, `/etc/init.d/ratelimit`, `/etc/config/ratelimit`
and the ifup hotplug hook. Its dependencies (tc, kmod-ifb, ucode-mod-log) come
from the official feeds. The upstream Makefile has no PKG_SOURCE, it installs
straight from `files/`, which is why a plain directory copy is enough.

### The contract uspot calls

uspot (the image ships 2026.06.30~87080bfa-r1, from the openwrt-25.12 feed; this
table was read from 8599a96 and has not been re-checked against the shipped
version) talks to a
ubus object named `ratelimit`:

| uspot call | arguments it sends |
| --- | --- |
| `client_set` | `device`, `address` (client MAC), `rate_egress` (bps), `rate_ingress` (bps), `defaults` (name) |
| `client_delete` | `device`, `address` |
| `device_delete` | `device` |

uspot fills `rate_egress` from `WISPr-Bandwidth-Max-Down` (or
`ChilliSpot-Bandwidth-Max-Down` x 1000), `rate_ingress` from the Up attributes,
and `defaults` from the `ratelimit_def` uci option. ratelimit registers exactly
those methods (`client_set`, `client_delete`, `device_delete`, `defaults_set`,
`reload`), so no glue code of our own is needed.

### What to check on a real unit

- uspot's `device` option must match the device name ratelimit learns from
  netifd at ifup. On this board the client-facing device is `br-lan`, not
  `eth0`.
- Limits are unproven until someone sets one and measures throughput on a
  device. Nothing here proves the shaper works.
- The vendored copy rewrites the daemon's `??=` uses as explicit null checks, and
  this image's ucode (2026.01.16~85922056-r2) parses the operator anyway; LuCI
  and firewall use it too. Reverting those edits is Router+'s open decision, not
  this repository's.

## Known unknowns

* The header field `usrfs_ofs` is not used by OpenWrt and is 0 in every image
  that could be inspected. The vendor's own value is unknown.
* A second-hand report describes the vendor layout with the kernel at
  `0x1e0000` inside each slot. Every image built with the original
  `mkhbeimage` uses `kernel_ofs = 0x100`, and those images were flashed and
  booted through the vendor upgrade page, so `0x100` is what this port
  produces.
* The bootloader is closed; whether it also validates the version bytes is
  unknown. They are set to 23.5.0.0.

## Repository quirk: one file mode differs from the tree it was verified against

`package/capl6000-product/files/etc/uci-defaults/94-routerplus-openssl-legacy`
is committed with mode `100644` instead of `100755`, because it was added
through GitHub's web editor, which cannot set the executable bit.

This is cosmetic, not a content difference. The package Makefile installs it
with `$(INSTALL_BIN)`, which sets `0755` in the image whatever the source mode
is. A tree comparison against a local checkout will show a mode change on that
one path and no content change on any path; read it as that.
