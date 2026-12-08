#!/bin/bash
# Build OpenWrt 23.05.6 for the Hanbit Electronics / LG U+ CAPL-6000.
# Run from a checkout of this repository; the images land in ./out/.
#
# Everything is copied to out/build.log as it runs, so a failed job can be
# read afterwards instead of guessing. Each step says what it was doing when
# it failed; nothing here ends in a bare "exit 1".
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
OUT="$REPO_DIR/out"
LOG="$OUT/build.log"
OWRT="$REPO_DIR/openwrt"
OPENWRT_TAG="v23.05.6"

# Our own packages come from their own repository as a feed, pinned to a tag.
# A branch would let the same commit build different images over time.
ROUTERPLUS_FEED_REPO="https://github.com/mustafa-gamal-ai/router-plus-openwrt.git"
ROUTERPLUS_FEED_REF="v0.1.3"
IMAGE_LIMIT_KIB=15232
IMAGE_PREFIX="openwrt-ath79-generic-hanbit_capl-6000"
INITRAMFS="$IMAGE_PREFIX-initramfs-kernel.bin"
SYSUPGRADE="$IMAGE_PREFIX-squashfs-sysupgrade.bin"
# The Breed variant: the same kernel and rootfs with no Hanbit header, so the stock ath79 uImage + squashfs splitters find
# them. Its own device name, so its files cannot be confused with the vendor pair.
BREED_PREFIX="openwrt-ath79-generic-hanbit_capl-6000-breed"
BREED_INITRAMFS="$BREED_PREFIX-initramfs-kernel.bin"
BREED_SYSUPGRADE="$BREED_PREFIX-squashfs-sysupgrade.bin"

mkdir -p "$OUT"
: > "$LOG"
exec > >(tee -a "$LOG") 2>&1

say() { echo; echo "== $*"; }
fail() { echo; echo "BUILD FAILED: $*"; exit 1; }
trap 'echo; echo "BUILD FAILED: line $LINENO exited with status $?"' ERR

say "freeing disk space"
sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc \
	/opt/hostedtoolcache/CodeQL /usr/local/share/boost /usr/local/lib/node_modules \
	/opt/az /opt/pipx
sudo apt-get clean
df -h /

say "build dependencies"
sudo apt-get update
sudo apt-get install -y --no-install-recommends \
	build-essential file g++ gawk gettext git libelf-dev libncurses5-dev \
	libncursesw5-dev libssl-dev python3 python3-distutils python3-setuptools \
	rsync subversion swig time unzip wget xsltproc zlib1g-dev

say "clone OpenWrt $OPENWRT_TAG"
rm -rf "$OWRT"
git clone --depth 1 --branch "$OPENWRT_TAG" \
	https://github.com/openwrt/openwrt.git "$OWRT" ||
	fail "could not clone openwrt $OPENWRT_TAG"

say "apply CAPL-6000 board support"
cd "$OWRT"
git apply --verbose "$REPO_DIR/0001-ath79-add-hanbit-capl-6000-support.patch" ||
	fail "the board patch does not apply to $OPENWRT_TAG"
install -m 0755 "$REPO_DIR/mkhbeimage.py" scripts/mkhbeimage.py

say "apply the Breed variant (same rootfs, no vendor header)"
git apply --verbose "$REPO_DIR/0002-ath79-add-hanbit-capl-6000-breed-variant.patch" ||
	fail "the Breed variant patch does not apply on top of the board patch"

say "vendored packages"
cp -a "$REPO_DIR/package/ratelimit" package/ratelimit
cp -a "$REPO_DIR/package/capl6000-defaults" package/capl6000-defaults
ls -l package/ratelimit/Makefile package/capl6000-defaults/Makefile

say "LLVM/BPF toolchain"
# uspot's Kconfig dependency is @HAS_BPF_TOOLCHAIN, and uspot compiles an
# eBPF classifier at build time. On 23.05 the symbol is set by exactly two
# things: a prebuilt llvm-bpf/ tree at the top of the source tree
# (USE_LLVM_PREBUILT, which defaults on when llvm-bpf/.llvm-version exists),
# or an LLVM built from source (USE_LLVM_BUILD, which needs BUILDBOT). None
# of the USE_LLVM_* symbols has a prompt, so the seed config cannot select
# them; without this step defconfig drops uspot and the image has no hotspot.
# bpf.mk looks for clang, llc, opt, llvm-dis and llvm-strip in the same
# directory, so they are symlinked side by side.
prepare_llvm_bpf() {
	local d major version
	for d in $(ls -d /usr/lib/llvm-*/bin 2>/dev/null | sort -rV) /usr/bin; do
		[ -x "$d/clang" ] && [ -x "$d/llc" ] && [ -x "$d/opt" ] &&
			[ -x "$d/llvm-dis" ] && [ -x "$d/llvm-strip" ] || continue
		major=$("$d/clang" -dM -E - </dev/null 2>/dev/null |
			awk '/__clang_major__/ {print $3}') || continue
		[ -n "$major" ] && [ "$major" -ge 12 ] || continue
		version=$("$d/clang" --version 2>/dev/null |
			awk '/clang version/ {for (i = 1; i <= NF; i++)
				if ($i == "version") { print $(i + 1); exit }}')
		rm -rf "$OWRT/llvm-bpf"
		mkdir -p "$OWRT/llvm-bpf/bin"
		for t in clang llc opt llvm-dis llvm-strip; do
			ln -s "$d/$t" "$OWRT/llvm-bpf/bin/$t"
		done
		echo "${version:-$major}" >"$OWRT/llvm-bpf/.llvm-version"
		echo "using $d (clang ${version:-$major})"
		return 0
	done
	return 1
}
if ! prepare_llvm_bpf; then
	say "no usable LLVM on PATH, installing llvm/clang"
	sudo apt-get install -y --no-install-recommends clang llvm
	prepare_llvm_bpf ||
		fail "no LLVM >= 12 providing clang, llc, opt, llvm-dis and llvm-strip was found; uspot cannot be built without the BPF toolchain"
fi

say "feeds"
# The release's own feed list stays exactly as it ships; our line is appended
# and pinned to a tag. This is the only place our packages enter the tree.
cp feeds.conf.default feeds.conf || fail "no feeds.conf.default in the tree"
echo "src-git routerplus $ROUTERPLUS_FEED_REPO^$ROUTERPLUS_FEED_REF" >>feeds.conf
grep '^src-git routerplus ' feeds.conf
./scripts/feeds update -a || fail "scripts/feeds update -a failed"
./scripts/feeds install -a || fail "scripts/feeds install -a failed"
[ -d package/feeds/routerplus/routerplus-tunnel ] ||
	fail "the routerplus feed did not install: check $ROUTERPLUS_FEED_REF in $ROUTERPLUS_FEED_REPO"
ls -l package/feeds/routerplus/

say "configure"
cp "$REPO_DIR/capl6000-seed.config" .config
make defconfig || fail "make defconfig failed"
bash "$REPO_DIR/scripts/check-config.sh" "$OWRT" "$REPO_DIR/capl6000-seed.config" ||
	fail "the seed config did not survive make defconfig (report above)"
grep -E 'CONFIG_TARGET_ath79_generic_DEVICE|CONFIG_PACKAGE_(uspot|ratelimit|capl6000)|CONFIG_HAS_BPF_TOOLCHAIN|CONFIG_PACKAGE_(libustream|px5g|wpad|dnsmasq)' .config | sort

say "probe the vendored ratelimit package"
make package/ratelimit/download V=s || fail "package/ratelimit download failed; its Makefile is broken"

say "download"
make -j"$(nproc)" download || fail "make download failed"

say "build"
if ! time make -j"$(nproc)"; then
	say "world failed; re-running the install phase verbosely so the error is visible"
	make package/install V=s || true
	fail "the build failed; the error is above"
fi

say "collect and verify"
BIN="$OWRT/bin/targets/ath79/generic"
[ -d "$BIN" ] || fail "no $BIN: the build produced no image directory"
missing=""
for f in "$INITRAMFS" "$SYSUPGRADE" "$BREED_INITRAMFS" "$BREED_SYSUPGRADE"; do
	[ -f "$BIN/$f" ] || missing="$missing $f"
done
if [ -n "$missing" ]; then
	echo "---- contents of $BIN:"
	ls -l "$BIN"
	fail "no sysupgrade image to download: missing$missing"
fi
cd "$BIN"

say "HBE header check (vendor web UI pair only: the Breed pair has no header by design)"
python3 "$REPO_DIR/mkhbeimage.py" verify "$INITRAMFS" "$SYSUPGRADE" ||
	fail "HBE header verification failed for one of the images"

say "firmware partition budget ($IMAGE_LIMIT_KIB KiB)"
limit_bytes=$((IMAGE_LIMIT_KIB * 1024))
over=""
for f in "$INITRAMFS" "$SYSUPGRADE" "$BREED_INITRAMFS" "$BREED_SYSUPGRADE"; do
	size=$(stat -c %s "$f")
	printf '%-64s %9d bytes  %6d KiB' "$f" "$size" "$((size / 1024))"
	if [ "$size" -gt "$limit_bytes" ]; then
		echo "  OVER LIMIT"
		over="$over $f"
	else
		echo "  ok"
	fi
done
[ -z "$over" ] || fail "image exceeds the $IMAGE_LIMIT_KIB KiB firmware partition:$over"

cp "$INITRAMFS" "$SYSUPGRADE" "$BREED_INITRAMFS" "$BREED_SYSUPGRADE" "$OUT/"
(
	cd "$OUT"
	sha256sum "$INITRAMFS" "$SYSUPGRADE" "$BREED_INITRAMFS" "$BREED_SYSUPGRADE" >checksums.txt
	cat checksums.txt
)

{
	echo "built: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
	echo "openwrt: $OPENWRT_TAG ($(git -C "$OWRT" rev-parse HEAD))"
	echo "repository: $(git -C "$REPO_DIR" rev-parse HEAD 2>/dev/null || echo unknown)"
	echo "bpf toolchain: $(readlink -f "$OWRT/llvm-bpf/bin/clang")"
} >"$OUT/build-info.txt"
cat "$OUT/build-info.txt"

say "done"
