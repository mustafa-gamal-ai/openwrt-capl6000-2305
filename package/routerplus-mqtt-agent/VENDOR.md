# Where this package comes from

`files/usr/sbin/routerplus-mqtt-agent` and `files/etc/init.d/routerplus-mqtt` are
not written here. They are the two heredocs inside

  MustafaGamal8/router-plus-v3-server
  onboarding-scripts/stage3-extras/80-mqtt-agent.sh
  commit 4eace16 ("router network: run Wi-Fi and DNS over MQTT instead of SSH")

extracted byte for byte: the body of the `<<'EOF_MQTT'` heredoc that the server's
Stage 3 script writes to /usr/sbin/routerplus-mqtt-agent, and the body of the
`<<'EOF_SVC'` heredoc it writes to /etc/init.d/routerplus-mqtt.

Keep them identical to that file. The server's verification step checks
`pgrep -f "[r]outerplus-mqtt-agent"`, reads /etc/routerplus/mqtt.conf and
/etc/routerplus/stage3.status, so a renamed binary, a moved config or a changed
process name fails Stage 3 on every router until the server's manifest changes
with it.

What the package deliberately does not do:

* It ships no /etc/routerplus/mqtt.conf. The broker host, port, username,
  password, CA and gateway id are issued per router by the server and written
  into that file during onboarding. With no file the agent exits 2.
* It does not create /etc/routerplus/stage3.status. That is the onboarding
  script's proof of a successful broker login (accepted / refused / no_client /
  skipped) and belongs to the run that provisioned the credentials.

The agent's `stats` action calls /usr/sbin/routerplus-stats, which comes from
stage3-extras/85-telemetry.sh and is not part of this package; without it the
agent answers `{"ok":false,"error":"stats_unavailable"}` and keeps running.
