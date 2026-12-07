# Vendored: ratelimit

Upstream: https://github.com/f00b4r0/ratelimit (branch `next`)
Pinned commit: 125fff7fab6b0f58a17fe1eb1d0a9622d457f6b1 (2025-06-15, "disable verbose debug logging")
License: MIT (upstream LICENSE file not copied; see upstream repo)

Copied from upstream with exactly one local patch:

  * files/usr/sbin/ratelimit: three uses of ucode's `??=` assignment operator were
    rewritten as explicit null checks (`if (x == null) x = ...;`). 23.05 ships ucode
    2023-11-07 and `??=` support there is unconfirmed; `??` and `?.` are fine, uspot
    itself uses them. Behaviour is identical: `a ??= b` assigns only when a is null.
    Revert this if a future ucode is confirmed to parse `??=`. Builds as a local package: the upstream Makefile has no
PKG_SOURCE, it installs straight from `files/`.

Dependencies (from upstream Makefile): tc, kmod-ifb, ucode-mod-log - all in the
openwrt-23.05 core/packages feeds.

Reason for vendoring: uspot's per-client bandwidth limits require the separate
`ratelimit` package by the same author. It is not in the openwrt-23.05 feed.
