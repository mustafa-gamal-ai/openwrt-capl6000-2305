#!/bin/bash
# Build ONLY the CAPL-6000 installer initramfs.
#
# This is the small RAM-only image that goes through the vendor page's
# upgrade.cgi into ONE 7,616 KiB stock firmware slot, once per unit, so the
# product image can then be written with sysupgrade. Same tree, same kernel and
# same board patch as the product build; the only difference is the package set
# in capl6000-installer.config - no luci, no uspot, no dnsmasq-full, no
# sstp-client, no px5g, nothing the installer does not need to boot, answer on
# 192.168.1.1 and fetch the product image.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
OUT="$REPO_DIR/out"
LOG="$OUT/build.log"
OWRT="$REPO_DIR/openwrt"
OPENWRT_TAG="v23.05.6"
SLOT_KIB=7616
MIN_HEADROOM_KIB=448
IMAGE_PREFIX="openwrt-ath79-generic-hanbit_capl-6000"
INITRAMFS="$IMAGE_PREFIX-initramfs-kernel.bin"
INSTALLER="capl6000-installer-initramfs-kernel.bin"

mkdir -p "$OUT"
: > "$LOG"
exec > >(tee -a "$LOG") 2>&1

say() { echo; echo "== $*"; }
fail() { echo; echo "BUILD FAILED: $*"; exit 1; }
trap 'echo; echo "BUILD FAILED: line $LINENO exited with status $?"' ERR

say "build dependencies"
sudo apt-get update
sudo apt-get install -y --no-install-recommends \
	build-essential file gawk gettext git libelf-dev libncurses5-dev \
	libncursesw5-dev libssl-dev python3 python3-distutils python3-setuptools \
	rsync subversion swig time unzip wget xsltproc zlib1g-dev

if [ ! -d "$OWRT/.git" ]; then
	say "clone OpenWrt $OPENWRT_TAG"
	git clone --depth 1 --branch "$OPENWRT_TAG" \
		https://github.com/openwrt/openwrt.git "$OWRT" ||
		fail "could not clone openwrt $OPENWRT_TAG"
	cd "$OWRT"
	say "apply CAPL-6000 board support"
	git apply --verbose "$REPO_DIR/0001-ath79-add-hanbit-capl-6000-support.patch" ||
		fail "the board patch does not apply to $OPENWRT_TAG"
	install -m 0755 "$REPO_DIR/mkhbeimage.py" scripts/mkhbeimage.py
	say "feeds"
	./scripts/feeds update -a || fail "scripts/feeds update -a failed"
	./scripts/feeds install -a || fail "scripts/feeds install -a failed"
else
	say "reusing the OpenWrt tree already at $OWRT"
	cd "$OWRT"
fi

say "configure the installer image"
cp "$REPO_DIR/capl6000-installer.config" .config
make defconfig || fail "make defconfig failed"
bash "$REPO_DIR/scripts/check-config.sh" "$OWRT" "$REPO_DIR/capl6000-installer.config" ||
	fail "the installer config did not survive make defconfig (report above)"
# a stale rootfs or a stale image in bin/ would hide what this pass produced
rm -rf "$OWRT"/build_dir/target-*/root-ath79 2>/dev/null || true
rm -f "$OWRT"/bin/targets/ath79/generic/*.bin 2>/dev/null || true

say "download"
make -j"$(nproc)" download || fail "make download failed"

say "build"
if ! time make -j"$(nproc)"; then
	say "world failed; re-running the install phase verbosely so the error is visible"
	make package/install V=s || true
	fail "the installer build failed; the error is above"
fi

BIN="$OWRT/bin/targets/ath79/generic"
cd "$BIN" || fail "no $BIN: the build produced no image directory"
[ -f "$INITRAMFS" ] || { ls -l; fail "no $INITRAMFS: the build produced no initramfs"; }

say "the installer must not carry the product packages"
MANIFEST="$IMAGE_PREFIX.manifest"
[ -f "$MANIFEST" ] || fail "no $MANIFEST next to the image"
forbidden="luci luci-ssl luci-app-firewall uhttpd px5g-mbedtls px5g-standalone
	uspot uspot-www uspotfilter ratelimit capl6000-defaults sstp-client
	mosquitto-client-ssl dnsmasq-full firewall4 nftables-json wpad-basic-mbedtls
	kmod-ath9k"
bad=""
for p in $forbidden; do
	if grep -qE "^${p} - " "$MANIFEST"; then
		bad="$bad $p"
	fi
done
if [ -n "$bad" ]; then
	echo "---- installer manifest:"
	cat "$MANIFEST"
	fail "the installer image still carries:$bad"
fi
echo "$(wc -l <"$MANIFEST") packages in the installer image"
cat "$MANIFEST"

say "HBE header"
python3 "$REPO_DIR/mkhbeimage.py" verify "$INITRAMFS" ||
	fail "the installer initramfs has no valid HBE header"

size=$(stat -c %s "$INITRAMFS")
kib=$((size / 1024))
headroom=$((SLOT_KIB - kib))
echo "installer initramfs   $size bytes  $kib KiB"
echo "stock firmware slot   $((SLOT_KIB * 1024)) bytes  $SLOT_KIB KiB (0x770000)"
echo "headroom              $headroom KiB"
[ "$kib" -le "$SLOT_KIB" ] ||
	fail "the installer initramfs is $kib KiB and does not fit the $SLOT_KIB KiB stock slot: over by $((kib - SLOT_KIB)) KiB"
[ "$headroom" -ge "$MIN_HEADROOM_KIB" ] ||
	fail "the installer initramfs is $kib KiB: inside the $SLOT_KIB KiB slot but with only $headroom KiB of headroom, below the $MIN_HEADROOM_KIB KiB this build requires"

cp "$INITRAMFS" "$OUT/$INSTALLER"
# the HBE header carries the output file name at 0x30..0x6f; name it after the
# file it is published as. The CRC covers [0x100, fw_length), so this field sits
# outside it and the header stays valid.
python3 - "$OUT/$INSTALLER" "$INSTALLER" <<'REWRITE'
import sys
path, name = sys.argv[1], sys.argv[2]
data = bytearray(open(path, "rb").read())
field = name.encode()[:63] + b"\x00"
data[0x30:0x70] = field + b"\xff" * (64 - len(field))
open(path, "wb").write(data)
print("fw_name in the header now reads:", name)
REWRITE
python3 "$REPO_DIR/mkhbeimage.py" verify "$OUT/$INSTALLER" ||
	fail "the renamed installer image fails HBE verification"

(
	cd "$OUT"
	sha256sum "$INSTALLER" >checksums.txt
	cat checksums.txt
)
{
	echo "built: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
	echo "openwrt: $OPENWRT_TAG ($(git -C "$OWRT" rev-parse HEAD))"
	echo "repository: $(git -C "$REPO_DIR" rev-parse HEAD 2>/dev/null || echo unknown)"
} >"$OUT/build-info.txt"
cat "$OUT/build-info.txt"
say "done"
