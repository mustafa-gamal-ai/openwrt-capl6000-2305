# Where this package comes from

`package/routerplus-tunnel` is the Router+ management tunnel, taken from

  mustafa-gamal-ai/router-plus-openwrt
  tag v0.1.3
  package/routerplus-tunnel/

The Makefile and the six files under `files/` are that tag byte for byte, with
the one exception described below. Keep them identical to it: the same package
ships to the CAPL-6000 field image from the other branch, and a divergence here
means the two products stop behaving the same way after a factory reset.

## The one local change

`files/etc/uci-defaults/95-routerplus-tunnel` upstream carries `TUNNEL_ONLY=1`
as a constant on the decisions block. Here the value is a uci option,
`routerplus.tunnel.tunnel_only`, with the old constant kept as the default used
when the option is unset:

  * the option is written into /etc/config/routerplus the first time the hook
    runs, so it shows up in `uci show routerplus` and survives a keep-settings
    upgrade;
  * the hook applies it either way: 1 closes 80, 443 and 22 from the LAN, 0
    removes those three rules again, so a unit can be flipped without a
    rebuild by setting the option and running the hook;
  * the default follows the hardware. `tplink,tl-wr842n-v1-16m` is the bench
    board and defaults to 0, so a tunnel that has never dialled cannot cost the
    web UI that would show why. Every other board, which is every product unit,
    defaults to 1.

Nothing else in the package differs. The interface, the zone, the supervisor,
the keepalive and the upgrade-keep list are upstream's.

## What it depends on

`sstp-client` (with `ppp`) and `ca-bundle` are already in both seeds;
`kmod-mppe` is not, and the seed that selects this package has to select it too,
or the SSTP dial fails at the MPPE negotiation rather than at authentication.
