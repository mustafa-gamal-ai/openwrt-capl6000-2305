#!/bin/bash
# Explain why a seed-config option did not survive `make defconfig`.
#
#   usage: scripts/check-config.sh <openwrt-dir> <seed-config>
#
# `make defconfig` silently drops a CONFIG_...=y line whose dependencies are
# not met: no warning, no error, and the package simply is not in the image.
# That is how the first CI run lost uspot. This script compares the seed
# config with the .config defconfig produced, and for every symbol that went
# missing it prints what the build system knows about the reason: the
# package's Depends line and the current value of each @-condition in it.
#
# It also refuses a config in which two packages that provide the same file are
# both selected: defconfig accepts that silently and opkg only rejects it at
# package/install, after the whole toolchain has compiled.
#
# Exit status: 0 when every =y line survived and nothing clashes, 1 otherwise.
set -uo pipefail

if [ $# -ne 2 ]; then
	echo "usage: $0 <openwrt-dir> <seed-config>" >&2
	exit 2
fi
owrt=$1
seed=$2
cfg=$owrt/.config
meta=$owrt/tmp/.packageinfo

[ -f "$cfg" ] || { echo "check-config: no $cfg" >&2; exit 2; }
[ -f "$seed" ] || { echo "check-config: no $seed" >&2; exit 2; }

# Current value of a symbol in .config, in a form worth printing.
value_of() {
	local sym=$1 line
	line=$(grep -m1 -E "^${sym}=" "$cfg")
	[ -n "$line" ] && { printf '%s' "$line"; return; }
	line=$(grep -m1 -E "^# ${sym} is not set" "$cfg")
	[ -n "$line" ] && { printf '%s' "$line"; return; }
	printf '<not in .config>'
}

# Depends line of a package, from the metadata dump.
depends_of() {
	[ -f "$meta" ] || return 0
	awk -v p="$1" '
		/^Package: / { cur = $2; next }
		cur == p && /^Depends:/ { sub(/^Depends:[ \t]*/, ""); print; exit }
	' "$meta"
}

# Print why one symbol is missing.
explain() {
	local sym=$1 pkg depends cond negate
	pkg=${sym#CONFIG_PACKAGE_}
	if [ "$pkg" != "$sym" ] && [ -n "$(depends_of "$pkg")" ]; then
		depends=$(depends_of "$pkg")
		echo "    depends: $depends"
		for cond in $(printf '%s\n' "$depends" | tr ' ' '\n' | grep '^@'); do
			cond=${cond#@}
			negate=0
			case $cond in
			'!'*) negate=1; cond=${cond#!} ;;
			esac
			if [ "$negate" = 1 ]; then
				echo "    condition !$cond: $(value_of "CONFIG_$cond")"
			else
				echo "    condition  $cond: $(value_of "CONFIG_$cond")"
			fi
		done
		case $depends in
		*HAS_BPF_TOOLCHAIN*)
			echo "    hint: uspot needs the BPF toolchain. 23.05 sets HAS_BPF_TOOLCHAIN only"
			echo "          when llvm-bpf/.llvm-version exists at the top of the OpenWrt tree"
			echo "          (or when LLVM is built from source); build.sh creates it."
			;;
		esac
	elif [ "$pkg" != "$sym" ]; then
		echo "    no package named '$pkg' in the package metadata at all."
		echo "    Either it does not exist in this tree/feed, or its Makefile cannot"
		echo "    be parsed (make -f package/$pkg/Makefile -n shows why)."
	fi
}

missing=0
while IFS= read -r sym; do
	if ! grep -qE "^${sym}=y$" "$cfg"; then
		missing=$((missing + 1))
		echo "MISSING $sym"
		explain "$sym"
	fi
done < <(grep -E '^CONFIG_[A-Za-z0-9_-]+=y$' "$seed" | sed 's/=y$//')

# Two packages that provide the same file, both selected. opkg refuses the
# image at package/install with check_data_file_clashes. libustream is the one
# that bit this repo: luci-ssl pulls libustream-mbedtls as a hard dependency, so
# an explicit libustream-openssl line in the seed gives two providers of
# /lib/libustream-ssl.so and the build dies 45 minutes later.
conflict=0
for group in \
	"libustream-mbedtls libustream-openssl libustream-wolfssl" \
	"px5g-mbedtls px5g-openssl px5g-wolfssl" \
	"wpad-basic-mbedtls wpad-mbedtls wpad-openssl wpad-basic-openssl wpad-wolfssl wpad-basic-wolfssl"; do
	selected=""
	for pkg in $group; do
		grep -qE "^CONFIG_PACKAGE_${pkg}=y$" "$cfg" && selected="$selected $pkg"
	done
	read -r -a chosen <<< "$selected"
	if [ "${#chosen[@]}" -gt 1 ]; then
		conflict=$((conflict + 1))
		echo "CLASH ${chosen[*]}: these provide the same files, opkg will refuse the image"
		echo "    keep one of them; the other arrives as a dependency if it is really needed"
	fi
done

if [ "$conflict" -ne 0 ]; then
	echo
	echo "$conflict mutually exclusive package group(s) are all selected in .config."
	echo "make defconfig accepts this; package/install fails much later."
	exit 1
fi

if [ "$missing" -ne 0 ]; then
	echo
	echo "$missing seed-config option(s) did not survive make defconfig."
	echo "The image would be built without them."
	exit 1
fi

echo "all $(grep -cE '^CONFIG_[A-Za-z0-9_-]+=y$' "$seed") seed-config options survived defconfig"
