#!/bin/bash
# Build OpenWrt 23.05.6 for the Hanbit Electronics / LG U+ CAPL-6000.
# Run from a checkout of this repository; the images land in ./out/.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
OUT="$REPO_DIR/out"
OPENWRT_TAG="v23.05.6"

echo "== freeing disk space =="
sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc \
	/opt/hostedtoolcache/CodeQL /usr/local/share/boost /usr/local/lib/node_modules \
	/opt/az /opt/pipx
sudo apt-get clean
df -h /

echo "== build dependencies =="
sudo apt-get update
sudo apt-get install -y --no-install-recommends \
	build-essential file g++ gawk gettext git libelf-dev libncurses5-dev \
	libncursesw5-dev libssl-dev python3 python3-distutils python3-setuptools \
	rsync subversion swig time unzip wget xsltproc zlib1g-dev

echo "== clone OpenWrt $OPENWRT_TAG =="
rm -rf "$REPO_DIR/openwrt"
git clone --depth 1 --branch "$OPENWRT_TAG" \
	https://github.com/openwrt/openwrt.git "$REPO_DIR/openwrt"
cd "$REPO_DIR/openwrt"

echo "== apply CAPL-6000 board support =="
git apply --verbose "$REPO_DIR/0001-ath79-add-hanbit-capl-6000-support.patch"
install -m 0755 "$REPO_DIR/mkhbeimage.py" scripts/mkhbeimage.py

echo "== vendored packages =="
cp -a "$REPO_DIR/package/ratelimit" package/ratelimit
cp -a "$REPO_DIR/package/capl6000-defaults" package/capl6000-defaults
ls -l package/ratelimit package/capl6000-defaults
git status --short

echo "== feeds =="
./scripts/feeds update -a
./scripts/feeds install -a

echo "== configure =="
cat "$REPO_DIR/capl6000-seed.config" >> .config
make defconfig
grep -E 'CONFIG_TARGET_ath79_generic_DEVICE|CONFIG_PACKAGE_(uspot|luci|dnsmasq)|CONFIG_(HAS_)?BPF' .config | sort

# the whole point of this build is the hotspot: refuse to produce an image
# that silently lost uspot because of a missing dependency
grep -q '^CONFIG_PACKAGE_uspot=y$' .config || {
	echo "ERROR: uspot was dropped from the config (dependency missing)"; exit 1; }
grep -q '^CONFIG_PACKAGE_uspot-www=y$' .config || {
	echo "ERROR: uspot-www was dropped from the config"; exit 1; }
grep -q '^CONFIG_PACKAGE_ratelimit=y$' .config || {
	echo "ERROR: ratelimit (vendored) was dropped from the config"; exit 1; }

export CCACHE_DIR="$REPO_DIR/.ccache"
mkdir -p "$CCACHE_DIR"
echo "== download =="
make -j"$(nproc)" download

echo "== build =="
time make -j"$(nproc)"

echo "== sdk / imagebuilder for package-only rebuilds =="
make -j"$(nproc)" target/sdk target/imagebuilder || echo "sdk/ib build skipped"

echo "== collect and verify =="
mkdir -p "$OUT"
cd bin/targets/ath79/generic
ls -l
file ./*.bin
{
	echo "== HBE header check =="
	python3 "$REPO_DIR/mkhbeimage.py" verify ./*initramfs-kernel.bin ./*squashfs-sysupgrade.bin
	echo
	echo "== sizes (firmware partition limit 15232 KiB) =="
	stat -c '%n %s bytes' ./*.bin
	echo
	echo "== sha256 =="
	sha256sum ./*.bin
} | tee "$OUT/verify.txt"
cp ./*.bin "$OUT/"
cp "$REPO_DIR"/openwrt/bin/targets/ath79/generic/*sdk*.tar.* "$OUT/" 2>/dev/null || true
cp "$REPO_DIR"/openwrt/bin/targets/ath79/generic/*imagebuilder*.tar.* "$OUT/" 2>/dev/null || true
[ -f profiles.json ] && cp profiles.json "$OUT/" || true
echo "done"
