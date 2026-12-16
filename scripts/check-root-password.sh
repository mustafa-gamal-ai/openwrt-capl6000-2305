#!/bin/sh
# Fail the build if the image would ship with no root password AND nothing in it that will ever set one.
#
#   sh scripts/check-root-password.sh <image-file | rootfs-dir>
#
# This reads the ARTIFACT - the file the build is about to publish - not the recipe. A check that read the recipe would pass
# every image since the first-boot hook was added and miss every one before it, which is the state that matters.
#
# Why an empty field is not automatically a failure: these images ship /etc/shadow with root's field empty on purpose, and
# /etc/uci-defaults/95-routerplus-product (image) or 96-routerplus-defaults (feed) sets the default password on the unit's
# first boot. So the artifact is judged on the pair - the field AND whether a writer travels in the same image:
#
# THIS WAS A DECISION, NOT A DEFAULT (16 Dec, recorded so the next reader does not re-open it by accident). Three shapes were
# put to the owner of the product: (A) ship empty and let the first-boot hook fill it, with this check enforcing that the
# filler travels in the artifact; (B) hash the default into /etc/shadow at build time so the image never ships empty; (C) make
# the hook fail the boot when it cannot set the password. A was chosen, C was ruled out (a box that will not boot is worse
# than a box with no password on a bench), and B is the thing to revisit if a single unit is ever found in the field with an
# empty field - B makes the exposure accepted on 16 Dec unconditional rather than first-boot-dependent, so it is a
# conversation, not a patch. Until then A is the design, and this check is what holds it:
#
#   field has a hash            PASS   a real password is in the image
#   field is '!' or '*'         PASS   deliberately locked, password login off; noted, not a fault
#   field empty, writer present PASS   empty by design, set on first boot; names the writer
#   field empty, no writer      FAIL   nothing in this image will ever set a password, and the box boots with 22 open
#
# Anything it cannot read is a FAIL, never a PASS: an unreadable artifact is not evidence of a good one.
set -u
TARGET="${1:-}"
[ -n "$TARGET" ] || { echo "usage: sh $0 <image-file | rootfs-dir>"; exit 2; }

fail() { echo "ROOT-PASSWORD CHECK FAILED: $*" >&2; exit 1; }
note() { echo "root-password check: $*"; }

WHAT=''
if [ -d "$TARGET" ]; then
  SHADOW=$(cat "$TARGET/etc/shadow" 2>/dev/null)
  WRITERS=$(ls "$TARGET/etc/uci-defaults" 2>/dev/null)
  WHAT="rootfs directory $TARGET"
else
  [ -f "$TARGET" ] || fail "$TARGET does not exist"
  SHADOW=''; WRITERS=''
  OFF=$(grep -abo 'hsqs' "$TARGET" 2>/dev/null | head -n 1 | cut -d: -f1)
  if [ -n "${OFF:-}" ]; then
    if ! command -v unsquashfs >/dev/null 2>&1; then
      fail "this image is squashfs (magic at byte $OFF) and unsquashfs is NOT INSTALLED on this host, so its root filesystem cannot be read. Install squashfs-tools and run the build again - Debian/Ubuntu: apt-get install -y squashfs-tools; Alpine: apk add squashfs-tools. This check will not pass an image it cannot open, so the build stops here until the tool is present."
    fi
    SHADOW=$(unsquashfs -o "$OFF" -cat "$TARGET" etc/shadow 2>/dev/null)
    WRITERS=$(unsquashfs -o "$OFF" -ls "$TARGET" etc/uci-defaults 2>/dev/null)
    [ -n "$SHADOW" ] && WHAT="squashfs at offset $OFF in $TARGET"
    [ -n "$WHAT" ] || fail "unsquashfs is installed and found the squashfs at byte $OFF, but could not read /etc/shadow out of $TARGET. That is an image or file problem, not a tooling one - unpack it by hand (unsquashfs -o $OFF $TARGET) and look."
  elif command -v debugfs >/dev/null 2>&1; then
    SHADOW=$(debugfs -R "cat /etc/shadow" "$TARGET" 2>/dev/null)
    WRITERS=$(debugfs -R "ls -l /etc/uci-defaults" "$TARGET" 2>/dev/null)
    [ -n "$SHADOW" ] && WHAT="ext4 filesystem in $TARGET"
    [ -n "$WHAT" ] || fail "no squashfs magic in $TARGET and debugfs could not open it as ext4. That is neither of the two shapes this check knows; unpack it by hand and read /etc/shadow before publishing."
  else
    fail "cannot read $TARGET: no squashfs magic found, and NEITHER unsquashfs NOR debugfs is installed on this host. Install squashfs-tools (Debian/Ubuntu: apt-get install -y squashfs-tools; Alpine: apk add squashfs-tools) - or e2fsprogs for an ext4 image - and run the build again."
  fi
fi

[ -n "${SHADOW:-}" ] || fail "no /etc/shadow inside $WHAT: the image has no root account file at all"
FIELD=$(printf '%s\n' "$SHADOW" | awk -F: '$1 == "root" { print $2; exit }')
case "$FIELD" in
  '')
    case "${WRITERS:-}" in
      *95-routerplus-product*) note "root field is empty in $WHAT and 95-routerplus-product travels in the image: empty by design, set on first boot"; exit 0 ;;
      *96-routerplus-defaults*) note "root field is empty in $WHAT and 96-routerplus-defaults travels in the image: empty by design, set on first boot"; exit 0 ;;
      *) fail "root field is EMPTY in $WHAT and no first-boot writer (95-routerplus-product / 96-routerplus-defaults) is in the image. This unit boots with no root password and the management ports open." ;;
    esac ;;
  '!'|'*'|'!'*|'*'*)
    note "root field is locked ('$FIELD') in $WHAT: password login is off by design, noted rather than failed"
    exit 0 ;;
  *)
    note "root field carries a hash in $WHAT: a real password is in the image"
    exit 0 ;;
esac
