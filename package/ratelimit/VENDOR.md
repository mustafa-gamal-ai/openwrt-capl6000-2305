# Vendored: ratelimit

Upstream: https://github.com/f00b4r0/ratelimit (branch `next`)
Pinned commit: 125fff7fab6b0f58a17fe1eb1d0a9622d457f6b1 (2025-06-15, "disable verbose debug logging")
License: MIT (upstream LICENSE file not copied; see upstream repo)

Copied from upstream with one local patch, plus whitespace differences:

  * files/usr/sbin/ratelimit: three uses of ucode's `??=` assignment operator were
    rewritten as explicit null checks (`if (x == null) x = ...;`). Behaviour is
    identical: `a ??= b` assigns only when a is null.
  * The same file was re-indented and one blank line removed. Apart from that
    whitespace, the three rewrites above are the only differences from upstream.

The rewrites were made for OpenWrt 23.05.6, whose base feed ships ucode
2024-07-11-1a8a0bcf-3. That interpreter's own LuCI uses the operator, so the
rewrites were precautionary rather than forced (`??` and `?.` are fine either way;
uspot's own scripts use `?.`, and uspotfilter, which ships in the same image, uses
`??=`). The reason does not apply to the image this tree builds either: the apk
database of the 25.12.6 image lists ucode 2026.01.16~85922056-r2, and the bundled
LuCI, firewall and Wi-Fi sources use the operator. Whether to revert the three
rewrites is a separate product decision that this document does not settle. Nothing
here has been tested on a unit.

Builds as a local package: the upstream Makefile has no PKG_SOURCE, it installs
straight from `files/`.

Dependencies, from the upstream Makefile (DEPENDS:=+tc +kmod-ifb +ucode-mod-log):
tc, kmod-ifb and ucode-mod-log. The 25.12.6 image's apk record for this package
lists kmod-ifb, libc, tc and ucode-mod-log, and resolves kmod-ifb 6.12.112-r1,
ucode-mod-log 2026.01.16~85922056-r2, and tc through tc-tiny, which carries htb,
u32, mirred, clsact and fq_codel. That is a record of what the image contains, not
a shaper check: no limit has been set and no throughput measured on a unit.

Reason for vendoring: uspot's per-client bandwidth limits require the separate
`ratelimit` package by the same author. The openwrt-25.12 packages feed carries
ratelimit 2025.06.15~125fff7f-r1, built from this same pinned upstream commit,
and the feed package uses the unpatched upstream file. It is vendored here anyway
so the build stays pinned to that commit and the local rewrite travels with it;
whether to stop vendoring is a separate product decision that this document does not
settle.
