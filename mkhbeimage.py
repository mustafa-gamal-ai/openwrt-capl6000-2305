#!/usr/bin/env python3
"""mkhbeimage - build or verify the HBE firmware container used by the
Hanbit Electronics / LG U+ CAPL-6000 (AR7241) router.

The original mkhbeimage host tool used by the OpenWrt 19.07 port is not
published. This is a reimplementation derived from two sources:

  * target/linux/generic/files/drivers/mtd/mtdsplit/mtdsplit_hanbit.c,
    which documents the 256 byte header and the two fields the kernel
    actually relies on (kernel_ofs, rootfs_ofs), and
  * the images built with the original tool and published in the
    koreapyj/openwrt-capl6000 releases (v1.0), used here as ground truth
    for every remaining field, including the CRC-32 range.

Header layout (all 32 bit fields big endian, 256 bytes total):

  off  size  field
  0x00   4   magic              0x13972174
  0x04   4   kernel_ofs         always 0x100; the parser rejects anything else
  0x08   4   rootfs_ofs         offset of the squashfs, 0 when there is none
  0x0c   1   version_major
  0x0d   1   version_minor
  0x0e   1   version_build
  0x0f   1   version_revision
  0x10   4   created_at         build time, unix epoch
  0x14   4   kernel_len         length of the kernel region (64 KiB aligned)
  0x18   4   usrfs_ofs          unused; 0 in every image inspected
  0x1c   4   fw_length          kernel_ofs + kernel_len
  0x20   4   fw_crc32           CRC-32 (zlib/IEEE) of [0x100, fw_length)
  0x24   4   unk1               0
  0x28   8   unk2               0
  0x30  64   fw_name            output file name, NUL terminated, 0xff padded
  0x70  48   hw_name            "CAPL-6000", NUL terminated, 0xff padded
  0xa0   8   unk3               0
  0xa8  32   unk4               0
  0xc8  56   unk5               0xff

Payload: the kernel is padded with 0xff so that the kernel region ends on a
64 KiB boundary; the root filesystem, when given, follows immediately, so
rootfs_ofs is always erase block aligned. fw_length stops at the end of the
kernel region, which is the range the bootloader checksum covers; the rootfs
is described only by rootfs_ofs (this is what mtdsplit_hanbit.c needs and it
keeps the checksummed region identical in meaning to the vendor format).

A Breed bootloader reads the firmware partition as a uImage followed by the
squashfs and does not understand the header at all, so a Breed image must be
the bare pair with nothing in front of it. `breed` checks that an image is
exactly that; `verify` checks the opposite, that an image carries a valid
header.

Usage:
  mkhbeimage.py [options] KERNEL [ROOTFS] OUTPUT
  mkhbeimage.py verify IMAGE [IMAGE...]
  mkhbeimage.py breed IMAGE [IMAGE...]
"""

import binascii
import os
import struct
import sys
import time

HDR_LEN = 256
MAGIC = 0x13972174
BLOCK = 0x10000
DEFAULT_HW_NAME = "CAPL-6000"
UNK5 = b"\xff" * 56
SQUASHFS_MAGIC = b"hsqs"
UIMAGE_MAGIC = 0x27051956


def pad_ff(data, size):
    if len(data) >= size:
        return data
    return data + b"\xff" * (size - len(data))


def str_field(text, size):
    raw = text.encode("utf-8", "replace")[: size - 1]
    return pad_ff(raw + b"\x00", size)


def build_header(kernel_len, rootfs_len, created_at, version, fw_name, hw_name):
    kernel_ofs = HDR_LEN
    rootfs_ofs = HDR_LEN + kernel_len if rootfs_len else 0
    fw_length = HDR_LEN + kernel_len
    return kernel_ofs, rootfs_ofs, fw_length


def make_image(kernel_path, rootfs_path, out_path, version, created_at,
               hw_name, pad_to=0):
    with open(kernel_path, "rb") as f:
        kernel = f.read()
    rootfs = b""
    if rootfs_path:
        with open(rootfs_path, "rb") as f:
            rootfs = f.read()

    kernel_len = len(pad_ff(kernel, ((HDR_LEN + len(kernel) + BLOCK - 1) // BLOCK) * BLOCK - HDR_LEN))
    kernel_region = pad_ff(kernel, kernel_len)

    kernel_ofs = HDR_LEN
    rootfs_ofs = HDR_LEN + kernel_len if rootfs else 0
    fw_length = HDR_LEN + kernel_len
    crc = binascii.crc32(kernel_region) & 0xFFFFFFFF

    major, minor, build, revision = version
    hdr = struct.pack(">IIIBBBBIIIII", MAGIC, kernel_ofs, rootfs_ofs,
                      major, minor, build, revision, int(created_at),
                      kernel_len, 0, fw_length, crc)
    hdr += b"\x00" * 4          # unk1
    hdr += b"\x00" * 8          # unk2
    hdr += str_field(os.path.basename(out_path), 64)
    hdr += str_field(hw_name, 48)
    hdr += b"\x00" * 8          # unk3
    hdr += b"\x00" * 32         # unk4
    hdr += UNK5
    assert len(hdr) == HDR_LEN, len(hdr)

    body = hdr + kernel_region + rootfs
    if pad_to and len(body) < pad_to:
        body += b"\xff" * (pad_to - len(body))

    with open(out_path, "wb") as f:
        f.write(body)

    print("%s: kernel %d bytes (region %d), rootfs %d bytes, rootfs_ofs 0x%x, "
          "fw_length 0x%x, crc32 0x%08x, total %d bytes"
          % (out_path, len(kernel), kernel_len, len(rootfs), rootfs_ofs,
             fw_length, crc, len(body)))


def verify(path):
    with open(path, "rb") as f:
        data = f.read()
    ok = True
    if len(data) < HDR_LEN:
        print("%s: FAIL too short (%d bytes)" % (path, len(data)))
        return False
    (magic, kernel_ofs, rootfs_ofs, vM, vm, vb, vr, created, kernel_len,
     usrfs_ofs, fw_length, crc) = struct.unpack(">IIIBBBBIIIII", data[:36])
    fw_name = data[48:112].split(b"\x00")[0].decode("utf-8", "replace")
    hw_name = data[112:160].split(b"\x00")[0].decode("utf-8", "replace")

    def chk(cond, msg):
        nonlocal ok
        if not cond:
            ok = False
            print("  FAIL %s" % msg)

    chk(magic == MAGIC, "magic 0x%08x != 0x%08x" % (magic, MAGIC))
    chk(kernel_ofs == HDR_LEN, "kernel_ofs 0x%x != 0x%x" % (kernel_ofs, HDR_LEN))
    chk(fw_length == HDR_LEN + kernel_len,
        "fw_length 0x%x != kernel_ofs+kernel_len 0x%x"
        % (fw_length, HDR_LEN + kernel_len))
    chk(fw_length <= len(data), "fw_length 0x%x beyond EOF 0x%x"
        % (fw_length, len(data)))
    if fw_length <= len(data):
        calc = binascii.crc32(data[HDR_LEN:fw_length]) & 0xFFFFFFFF
        chk(calc == crc, "crc32 0x%08x != header 0x%08x" % (calc, crc))
    if rootfs_ofs:
        chk(rootfs_ofs == HDR_LEN + kernel_len,
            "rootfs_ofs 0x%x != end of kernel region 0x%x"
            % (rootfs_ofs, HDR_LEN + kernel_len))
        chk(rootfs_ofs + 4 <= len(data), "rootfs_ofs beyond EOF")
        if rootfs_ofs + 4 <= len(data):
            chk(data[rootfs_ofs:rootfs_ofs + 4] == SQUASHFS_MAGIC,
                "no squashfs magic at rootfs_ofs 0x%x" % rootfs_ofs)
    if kernel_ofs + 4 <= len(data):
        ih = struct.unpack(">I", data[kernel_ofs:kernel_ofs + 4])[0]
        chk(ih == UIMAGE_MAGIC, "no uImage magic at kernel_ofs (0x%08x)" % ih)

    print("%s: %s" % (path, "OK" if ok else "FAILED"))
    print("  size %d bytes (0x%x), fw_name %r, hw_name %r, version %d.%d.%d.%d"
          % (len(data), len(data), fw_name, hw_name, vM, vm, vb, vr))
    print("  kernel_ofs 0x%x kernel_len 0x%x rootfs_ofs 0x%x fw_length 0x%x "
          "crc32 0x%08x created_at %d"
          % (kernel_ofs, kernel_len, rootfs_ofs, fw_length, crc, created))
    return ok


def verify_breed(path):
    """A Breed image must be a bare uImage with no HBE header in front of it.

    Breed reads the firmware partition as a uImage followed by the root
    filesystem, so the 256 byte header the LG bootloader needs is exactly what
    stops a Breed unit booting the image.
    """
    with open(path, "rb") as f:
        data = f.read()
    ok = True

    def chk(cond, msg):
        nonlocal ok
        if not cond:
            ok = False
            print("  FAIL %s" % msg)

    chk(len(data) > 4, "too short (%d bytes)" % len(data))
    if len(data) >= 4:
        first = struct.unpack(">I", data[:4])[0]
        chk(first != MAGIC,
            "starts with the HBE magic 0x%08x: that is an LG bootloader image and "
            "a Breed unit cannot boot it" % MAGIC)
        chk(first == UIMAGE_MAGIC,
            "no uImage magic at offset 0 (0x%08x)" % first)

    print("%s: %s" % (path, "OK, bare uImage, no HBE header" if ok else "FAILED"))
    return ok


def parse_version(text):
    parts = (text.split(".") + ["0", "0", "0", "0"])[:4]
    return tuple(int(p) for p in parts)


def main(argv):
    if len(argv) >= 2 and argv[1] == "verify":
        if len(argv) < 3:
            print("usage: mkhbeimage.py verify IMAGE [IMAGE...]")
            return 2
        return 0 if all(verify(p) for p in argv[2:]) else 1

    if len(argv) >= 2 and argv[1] == "breed":
        if len(argv) < 3:
            print("usage: mkhbeimage.py breed IMAGE [IMAGE...]")
            return 2
        return 0 if all(verify_breed(p) for p in argv[2:]) else 1

    pad_to = 0
    no_padding = False
    version = (23, 5, 0, 0)
    created_at = None
    hw_name = DEFAULT_HW_NAME
    positional = []
    i = 1
    while i < len(argv):
        a = argv[i]
        if a == "--no-padding":
            no_padding = True
        elif a == "--pad-to":
            i += 1
            pad_to = int(argv[i], 0)
        elif a == "--version":
            i += 1
            version = parse_version(argv[i])
        elif a == "--created":
            i += 1
            created_at = int(argv[i])
        elif a == "--hw-name":
            i += 1
            hw_name = argv[i]
        elif a in ("-h", "--help"):
            print(__doc__)
            return 0
        elif a.startswith("-"):
            print("unknown option %s" % a, file=sys.stderr)
            return 2
        else:
            positional.append(a)
        i += 1

    if len(positional) == 2:
        kernel_path, rootfs_path, out_path = positional[0], None, positional[1]
    elif len(positional) == 3:
        kernel_path, rootfs_path, out_path = positional
    else:
        print("usage: mkhbeimage.py [options] KERNEL [ROOTFS] OUTPUT",
              file=sys.stderr)
        return 2

    if created_at is None:
        created_at = int(os.environ.get("SOURCE_DATE_EPOCH", time.time()))
    make_image(kernel_path, rootfs_path, out_path, version, created_at,
               hw_name, 0 if no_padding else pad_to)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
