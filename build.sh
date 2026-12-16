#!/bin/bash
# Build OpenWrt 25.12.6 for the Hanbit Electronics / LG U+ CAPL-6000.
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
OPENWRT_TAG="v25.12.6"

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

# The log is written straight to a file and mirrored to the job log by a
# tail, instead of the script's output being piped through tee. A pipe is a
# hazard here: if tee stops draining, every later write blocks and the job
# sits silent with the runner still alive, which looks exactly like a build
# that has hung. Writes to a file cannot block on a reader, and if the tail
# dies the build carries on and the log is still on disk for the upload step.
tail -n +1 -F -s 1 "$LOG" &
TAIL_PID=$!
exec >>"$LOG" 2>&1
trap 'kill "$TAIL_PID" 2>/dev/null || true' EXIT

say() { echo; echo "== $*"; }
fail() { echo; echo "BUILD FAILED: $*"; exit 1; }

# Every step that waits on the network or on a compiler gets a hard deadline.
# A deadline that fires FAILS the job: nothing is uploaded, and the log names
# the step that ran out of time. A half-built image that looks like a success
# is worse than no image.
TMO_SETUP=900        # 15 min: apt, the source clone, feeds, defconfig
TMO_DOWNLOAD=2700    # 45 min: make download
TMO_BUILD=12600      # 3.5 h: the world build, inside the job's 350 min

run_limited() {
	local secs="$1" label="$2" rc=0
	shift 2
	echo "== $label (deadline ${secs}s)"
	timeout --signal=TERM --kill-after=30 "$secs" "$@" || rc=$?
	case "$rc" in
	0) return 0 ;;
	124) fail "$label timed out after ${secs}s" ;;
	137) fail "$label did not stop after ${secs}s and was killed" ;;
	*) fail "$label failed with status $rc" ;;
	esac
}

trap 'echo; echo "BUILD FAILED: line $LINENO exited with status $?"' ERR

# Every command is traced with a UTC timestamp, so a run that goes quiet can
# be read back to the exact command it was sitting in.
PS4='+ $(date -u +%H:%M:%S) '
set -x

say "freeing disk space"
sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc \
	/opt/hostedtoolcache/CodeQL /usr/local/share/boost /usr/local/lib/node_modules \
	/opt/az /opt/pipx
sudo apt-get clean
df -h /

say "build dependencies"
run_limited "$TMO_SETUP" "apt-get update" sudo apt-get update
run_limited "$TMO_SETUP" "apt-get install build dependencies" \
	sudo apt-get install -y --no-install-recommends \
	build-essential file g++ gawk gettext git libelf-dev libncurses5-dev \
	libncursesw5-dev libssl-dev python3 python3-distutils python3-setuptools \
	rsync subversion swig time unzip wget xsltproc zlib1g-dev

say "clone OpenWrt $OPENWRT_TAG"
# The workflow restores a cache into openwrt/ before this script starts: the
# package downloads (dl/), the compiled toolchain and host tools (staging_dir/)
# and the build trees (build_dir/). The source itself is still cloned fresh
# every run, so the tree always matches the tag and the board patches always
# apply to a clean checkout. The three cached directories are moved aside for
# the wipe and put back after it, which is what lets a cache hit survive it.
# On a cold run there is nothing to move and both loops do nothing.
CACHE_KEEP="$REPO_DIR/.cache-keep"
rm -rf "$CACHE_KEEP"
mkdir -p "$CACHE_KEEP"
for d in dl build_dir staging_dir; do
	if [ -d "$OWRT/$d" ]; then
		echo "keeping cached $d"
		mv "$OWRT/$d" "$CACHE_KEEP/$d"
	fi
done
rm -rf "$OWRT"
run_limited "$TMO_SETUP" "clone OpenWrt $OPENWRT_TAG" \
	git clone --depth 1 --branch "$OPENWRT_TAG" \
	https://github.com/openwrt/openwrt.git "$OWRT"
for d in dl build_dir staging_dir; do
	if [ -d "$CACHE_KEEP/$d" ]; then
		echo "restored cached $d"
		mv "$CACHE_KEEP/$d" "$OWRT/$d"
	fi
done
rmdir "$CACHE_KEEP" 2>/dev/null || true

say "apply CAPL-6000 board support"
cd "$OWRT"
git apply --verbose "$REPO_DIR/0001-ath79-add-hanbit-capl-6000-support.patch" ||
	fail "the board patch does not apply to $OPENWRT_TAG"
install -m 0755 "$REPO_DIR/mkhbeimage.py" scripts/mkhbeimage.py

say "apply the Breed variant (same rootfs, no vendor header)"
git apply --verbose "$REPO_DIR/0002-ath79-add-hanbit-capl-6000-breed-variant.patch" ||
	fail "the Breed variant patch does not apply on top of the board patch"

say "rootfs overlay"
# files/ is OpenWrt's own override directory: whatever is under it lands in the
# image rootfs after every package is installed. That is how the three ACCEPT
# rules for SSH, HTTP and HTTPS end up in the shipped /etc/config/firewall
# itself, instead of only appearing after the first-boot hook has run.
# Shipping that file from a package would be a conffile clash with firewall4,
# which owns /etc/config/firewall.
[ -d "$REPO_DIR/files" ] || fail "no files/ overlay in the repository"
mkdir -p "$OWRT/files"
cp -a "$REPO_DIR/files/." "$OWRT/files/"

say "vendored packages"
# Everything the image adds to the release lives here, in this repository, and
# not in a feed pinned to a tag somewhere else. The Router+ feed is gone: its
# tunnel package is replaced by the product layer below, and its defaults
# package is vendored so a tag in another repository cannot change this image.
for p in ratelimit capl6000-defaults routerplus-defaults capl6000-product; do
	cp -a "$REPO_DIR/package/$p" "package/$p"
	ls -l "package/$p/Makefile" || fail "vendored package $p has no Makefile"
done

say "LLVM/BPF toolchain"
# uspot's Kconfig dependency is @HAS_BPF_TOOLCHAIN, and uspot compiles an
# eBPF classifier at build time. On 25.12, as on 23.05, the symbol is set by
# exactly two things: a prebuilt llvm-bpf/ tree at the top of the source tree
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
	run_limited "$TMO_SETUP" "apt-get install llvm/clang" \
		sudo apt-get install -y --no-install-recommends clang llvm
	prepare_llvm_bpf ||
		fail "no LLVM >= 12 providing clang, llc, opt, llvm-dis and llvm-strip was found; uspot cannot be built without the BPF toolchain"
fi

say "feeds"
# The release's own feed list, unmodified. This image takes nothing from the
# Router+ feed any more: the tunnel package is gone and its defaults are
# vendored above, so the only feeds are the ones the release ships.
cp feeds.conf.default feeds.conf || fail "no feeds.conf.default in the tree"
run_limited "$TMO_SETUP" "feeds update -a" ./scripts/feeds update -a
run_limited "$TMO_SETUP" "feeds install -a" ./scripts/feeds install -a

say "sstp-client: drop the file that clashes with ppp"
# 25.12's ppp and sstp-client both ship /etc/ppp/chap-secrets, and the image
# build refuses the result at package/install:
#   ERROR: sstp-client-1.0.20-r1: trying to overwrite etc/ppp/chap-secrets
#          owned by ppp-2.5.2-r4.
# apk is stricter about this than opkg was on 23.05. The file is an example,
# and the client's v2 script deletes it on every router anyway
# ("rm -rf /etc/ppp/chap-secrets"), so it comes out of sstp-client rather than
# out of ppp, which keeps its own copy.
SSTP=feeds/packages/net/sstp-client
[ -f "$SSTP/Makefile" ] || fail "no $SSTP/Makefile: the packages feed did not install"
grep -q 'etc/ppp/chap-secrets' "$SSTP/Makefile" ||
	fail "sstp-client no longer installs chap-secrets: the workaround in build.sh is stale, remove it"
sed -i '\#/etc/ppp/chap-secrets#d' "$SSTP/Makefile"
rm -f "$SSTP/files/etc/ppp/chap-secrets"
if grep -q 'chap-secrets' "$SSTP/Makefile"; then
	fail "chap-secrets is still named in the sstp-client Makefile"
fi
echo "chap-secrets removed from sstp-client; ppp keeps its own"

say "configure"
cp "$REPO_DIR/capl6000-seed.config" .config
run_limited "$TMO_SETUP" "make defconfig" make defconfig
bash "$REPO_DIR/scripts/check-config.sh" "$OWRT" "$REPO_DIR/capl6000-seed.config" ||
	fail "the seed config did not survive make defconfig (report above)"
grep -E 'CONFIG_TARGET_ath79_generic_DEVICE|CONFIG_PACKAGE_(uspot|ratelimit|capl6000)|CONFIG_HAS_BPF_TOOLCHAIN|CONFIG_PACKAGE_(libustream|px5g|wpad|dnsmasq)' .config | sort

say "probe the vendored ratelimit package"
run_limited "$TMO_SETUP" "package/ratelimit download" \
	make package/ratelimit/download V=s

say "download"
run_limited "$TMO_DOWNLOAD" "make download" make -j"$(nproc)" download

say "build"
build_rc=0
time timeout --signal=TERM --kill-after=60 "$TMO_BUILD" make -j"$(nproc)" || build_rc=$?
if [ "$build_rc" -ne 0 ]; then
	say "world failed; re-running the install phase verbosely so the error is visible"
	make package/install V=s || true
	if [ "$build_rc" -eq 124 ]; then
		fail "the build timed out after ${TMO_BUILD}s"
	fi
	if [ "$build_rc" -eq 137 ]; then
		fail "the build did not stop after ${TMO_BUILD}s and was killed"
	fi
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

say "root password check (the artifact, not the recipe)"
# The image ships /etc/shadow with root's field empty and the first-boot hook sets the default; a build whose image lost
# the hook, or whose shadow carries something unexpected, is the state that puts a unit on the internet with no password.
# So the check reads the root filesystem out of the image we are about to publish - not the recipe, which would pass every
# image built since the hook was added and miss the ones before it - and fails the build rather than logging about it.
for f in "$SYSUPGRADE" "$BREED_SYSUPGRADE"; do
	sh "$REPO_DIR/scripts/check-root-password.sh" "$f" ||
		fail "the produced image $f would ship without a root password (see the check above)"
done

say "Breed check (the Breed pair must be a bare uImage, with no HBE header)"
# The two pairs are only useful if each carries what its own bootloader reads.
# The header check above proves the LG pair has one; this proves the Breed pair
# does not, which is the property that decides whether a Breed unit boots it.
python3 "$REPO_DIR/mkhbeimage.py" breed "$BREED_INITRAMFS" "$BREED_SYSUPGRADE" ||
	fail "a Breed image carries the HBE header, or is not a uImage: a Breed unit cannot boot it"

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

say "name the artifacts by boot path"
# Two boot paths reach this board and they need different bytes. The stock LG
# bootloader and the vendor web UI read the 256 byte HBE header; Breed reads the
# firmware partition as a uImage followed by the squashfs and will not boot an
# image that starts with that header. Both pairs used to be published under the
# names the build tree uses, where the only difference is a "-breed" inside the
# device name, and a unit was flashed with the LG image from the Breed menu: the
# header made it unbootable and Breed fell back to its own menu.
#
# The images are copied out under names that say which boot path they are for,
# and artifacts.txt says it in words as well. The bytes are exactly what the
# build produced: nothing about what a normal sysupgrade installs changes, and
# the LG pair is still the image the vendor web UI takes.
OUT_LG_INITRAMFS=capl-6000-lg-bootloader-initramfs.bin
OUT_LG_SYSUPGRADE=capl-6000-lg-bootloader-sysupgrade.bin
OUT_BREED_INITRAMFS=capl-6000-breed-bootloader-initramfs.bin
OUT_BREED_SYSUPGRADE=capl-6000-breed-bootloader-sysupgrade.bin

cp "$INITRAMFS" "$OUT/$OUT_LG_INITRAMFS"
cp "$SYSUPGRADE" "$OUT/$OUT_LG_SYSUPGRADE"
cp "$BREED_INITRAMFS" "$OUT/$OUT_BREED_INITRAMFS"
cp "$BREED_SYSUPGRADE" "$OUT/$OUT_BREED_SYSUPGRADE"
# OpenWrt writes a manifest of every installed package beside the images. It is
# the build's own record of what is in the image, which is the difference between
# a package the seed does not name and a package that is not there. The name it
# writes is the build's business, not ours: a copy that constructs one name
# carries nothing when that name is wrong, and that is what this build did. Take
# whatever .manifest is there, and say which ones went into the artifact.
MANIFESTS=
for m in "$BIN"/*.manifest; do
	[ -f "$m" ] || continue
	cp "$m" "$OUT/"
	MANIFESTS="$MANIFESTS $(basename "$m")"
done
if [ -n "$MANIFESTS" ]; then
	MANIFEST_TEXT="Package lists from the build:"
	for m in $MANIFESTS; do MANIFEST_TEXT="$MANIFEST_TEXT
  $m"; done
else
	MANIFEST_TEXT="No package list in this build: OpenWrt wrote no .manifest beside the images."
	echo "WARNING: no .manifest in $BIN, this build carries no package list" >&2
fi

cat >"$OUT/artifacts.txt" <<ARTIFACTS
CAPL-6000 images, built $(date -u +%Y-%m-%dT%H:%M:%SZ)

Flash the artifact that matches the bootloader on the unit. The two pairs are
not interchangeable.

  $OUT_LG_SYSUPGRADE
      Stock LG bootloader, and the vendor web UI. Starts with the 256 byte HBE
      header that bootloader expects.
  $OUT_LG_INITRAMFS
      Same boot path, RAM only, nothing is written to flash.
  $OUT_BREED_SYSUPGRADE
      Breed. A bare uImage followed by the squashfs, no HBE header, which is
      what a Breed unit can boot.
  $OUT_BREED_INITRAMFS
      Same boot path, RAM only.

The first four bytes say which is which, without flashing anything:
  LG pair     13 97 21 74    (HBE magic 0x13972174)
  Breed pair  27 05 19 56    (uImage magic 0x27051956)

Names inside the OpenWrt build tree, for anyone reproducing the build:
  $INITRAMFS -> $OUT_LG_INITRAMFS
  $SYSUPGRADE -> $OUT_LG_SYSUPGRADE
  $BREED_INITRAMFS -> $OUT_BREED_INITRAMFS
  $BREED_SYSUPGRADE -> $OUT_BREED_SYSUPGRADE

sha256 of every artifact is in checksums.txt.

$MANIFEST_TEXT
ARTIFACTS

(
	cd "$OUT"
	sha256sum "$OUT_LG_INITRAMFS" "$OUT_LG_SYSUPGRADE" \
		"$OUT_BREED_INITRAMFS" "$OUT_BREED_SYSUPGRADE" >checksums.txt
	cat checksums.txt
)
cat "$OUT/artifacts.txt"

{
	echo "built: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
	echo "openwrt: $OPENWRT_TAG ($(git -C "$OWRT" rev-parse HEAD))"
	echo "repository: $(git -C "$REPO_DIR" rev-parse HEAD 2>/dev/null || echo unknown)"
	echo "bpf toolchain: $(readlink -f "$OWRT/llvm-bpf/bin/clang")"
} >"$OUT/build-info.txt"
cat "$OUT/build-info.txt"

say "done"
