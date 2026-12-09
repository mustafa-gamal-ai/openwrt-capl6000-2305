# Where the root password comes from, and how to audit it

Applies to the 25.12.6 image built from this branch (`capl-25.12`), and to the
23.05 image from the same repository in shape but not in file names: the 23.05
line had no root-password hook of its own.

Short version: a shipped unit that has not been through Stage 1 onboarding
logs in as `root` with `01000`, the same password on every unit. That is the
image default and it is the state the client chose, not a defect. It is also
the whole of the state, not a floor under a per-unit credential: on this board
nothing supplies a per-unit credential at first boot today.

The same password opens LuCI, because `/etc/config/rpcd` maps the LuCI login to
`$p$root`, so there is one door and not two.

## The chain, in the order it runs

1. `/etc/board.json` is not in the image. `/lib/preinit/82_config_generate`
   builds it on first boot from `/etc/board.d/*`, in preinit, before `S10boot`
   runs the uci-defaults scripts.
2. `/etc/board.d/05_fw_defaults` is where a per-unit credential can enter. It
   calls `/usr/sbin/fw_loadenv`, which runs `fw_printenv` and writes each
   U-Boot variable to `/var/run/uboot-env/<name>`. If
   `owrt_root_password_plain` or `owrt_root_password_hash` is there, it is
   written into `board.json` under `credentials` by
   `ucidef_set_root_password_plain` / `ucidef_set_root_password_hash`.
3. `/etc/uci-defaults/50-root-passwd` (upstream OpenWrt) reads that object: the
   hash is sed'ed into `/etc/shadow`, the plain password is fed to `passwd
   root`. With no `credentials` object it does nothing at all.
4. `/etc/uci-defaults/95-routerplus-product` (ours) then sets `01000`, but only
   if the root field in `/etc/shadow` is still empty. A per-unit credential
   therefore always wins, and the fallback can never overwrite one. It logs
   which branch it took, `root password set from the image default` or `root
   password already set, left alone`.
5. Order is guaranteed twice over: `uci_apply_defaults` in `/etc/init.d/boot`
   runs the scripts in `ls` order, so `50-root-passwd` sorts before
   `95-routerplus-product`; and `S10boot` runs before `S19dropbear` and
   `S50uhttpd`, so the password is in place before anything can accept a login.

## Why the per-unit path is inert on this board

`/etc/uci-defaults/30_uboot-envtools` has no case for `hanbit,capl-6000`. No
U-Boot environment device is registered for the board, `/etc/fw_env.config` is
not in the image, and `fw_printenv` has nothing to read. `fw_loadenv` therefore
writes no variables, `board.json` never carries a `credentials` object, and
step 3 above is a no-op on every unit.

So the credential path exists in the image and cannot fire on this hardware as
the image stands. Everything a unit gets comes from step 4.

Making it live is a real option and a client decision, not a default: it needs
one entry in `30_uboot-envtools` registering the board's environment device (its
offset and size in flash), after which the password rides in the bootloader
rather than in the image. Nothing in this repository does that. One thing that
cannot be settled from the image either way: whether the factory bootloader on
these units carries any `owrt_*` variable at all, since that lives in the flash
environment, not in the build.

## Two limits on the hook

- It runs only on a fresh overlay. A keep-settings upgrade never re-runs it, so
  an upgraded unit keeps whatever password it already had.
- It leaves any existing password alone, which is what lets a technician's own
  password survive an upgrade with settings kept.

## How to audit which units still have the image default

Complete audit, from outside the unit: Stage 1 onboarding is what replaces the
password, so a unit with no completed onboarding still has `01000`. The server's
own onboarding records are the complete audit and the only complete one.

Per unit, from the box itself: if `ssh root@<unit>` with `01000` succeeds, the
image default is still in place. That holds for LuCI too. Once a unit has been
onboarded the same test fails, which is what makes it a usable marker rather
than a guess.

Not an audit: the `root password set from the image default` line in the log.
It looks like one and is not. `/etc/config/system` is not in the image either,
so `logd` is RAM-only by default, and the line is gone at the next reboot
unless remote syslog is configured on that unit. A log line that looks like an
audit is worse than no log line, because it gets trusted.
