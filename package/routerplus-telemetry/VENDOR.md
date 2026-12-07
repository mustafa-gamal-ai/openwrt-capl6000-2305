# Where this package comes from

Every file under `files/` is a heredoc body lifted byte for byte out of

  MustafaGamal8/router-plus-v3-server
  onboarding-scripts/stage3-extras/85-telemetry.sh
  commit 4eace16 ("router network: run Wi-Fi and DNS over MQTT instead of SSH")

  files/usr/sbin/routerplus-stats                        <- the <<'EOF_STATS' heredoc
  files/etc/routerplus/scripts/network-read.sh           <- a <<'EOF_SLOT' heredoc
  files/etc/routerplus/scripts/wifi-set.sh               <- a <<'EOF_SLOT' heredoc
  files/etc/routerplus/scripts/dns-set.sh                <- a <<'EOF_SLOT' heredoc
  files/etc/routerplus/scripts/network-confirm.sh        <- a <<'EOF_SLOT' heredoc
  files/etc/routerplus/scripts/network-revert-state.sh   <- a <<'EOF_SLOT' heredoc
  files/etc/routerplus/scripts/dhcp-leases.sh            <- a <<'EOF_SLOT' heredoc

Nothing is rewritten. The MQTT agent publishes routerplus-stats' output on a
`stats` command and runs a script only by name out of /etc/routerplus/scripts,
so the file names are part of the protocol and must not drift from the server's.

The onboarding script installs the same files when Stage 3 runs, which is
harmless: it writes them again with identical contents. Shipping them in the
image means a router has them before onboarding and after a factory reset.

No credentials, no /etc/routerplus/mqtt.conf and no stage3.status are shipped
here; those belong to the run that provisions a router.
