#!/bin/sh
# Router+ : تغيير سيرفرات DNS مع نافذة تأكيد.
# القيم من ملف معطيات: servers (مفصولة بمسافات)، window، token.
# بنستخدم commit + إعادة تشغيل dnsmasq، مش إعادة تشغيل الشبكة، عشان نفق الإدارة مايقعش.
P="$1"
[ -f "$P" ] || { echo '{"ok":false,"code":"NO_PARAMS"}'; exit 2; }
get() { sed -n "s/^$1=//p" "$P" | head -1; }
SERVERS=$(get servers); WINDOW=$(get window); TOKEN=$(get token)
case "$TOKEN" in ''|*[!a-f0-9]*) echo '{"ok":false,"code":"BAD_TOKEN"}'; exit 2 ;; esac
case "$WINDOW" in ''|*[!0-9]*) WINDOW=90 ;; esac
[ -n "$SERVERS" ] || { echo '{"ok":false,"code":"NO_SERVERS"}'; exit 2; }
STAMP=$(date "+%Y%m%d-%H%M%S")
BK="/root/routerplus-network-backup/$STAMP"
mkdir -p "$BK" || { echo '{"ok":false,"code":"BACKUP_FAILED"}'; exit 3; }
cp -p /etc/config/dhcp "$BK/dhcp" 2>/dev/null || { echo '{"ok":false,"code":"BACKUP_FAILED"}'; exit 3; }
cp -p /etc/config/network "$BK/network" 2>/dev/null || true
MARK="/tmp/.rp-net-$TOKEN.ok"
REV="/tmp/.rp-net-$TOKEN.reverted"
rm -f "$MARK" "$REV"
uci -q delete dhcp.@dnsmasq[0].server 2>/dev/null || true
for s in $SERVERS; do uci add_list "dhcp.@dnsmasq[0].server=$s"; done
uci set dhcp.@dnsmasq[0].noresolv=0
uci commit dhcp || { uci revert dhcp 2>/dev/null; echo '{"ok":false,"code":"COMMIT_FAILED"}'; exit 4; }
/etc/init.d/dnsmasq restart >/dev/null 2>&1 || true
(
  sleep "$WINDOW"
  if [ ! -f "$MARK" ]; then
    cp -p "$BK/dhcp" /etc/config/dhcp
    uci commit dhcp
    [ -f "$BK/network" ] && cp -p "$BK/network" /etc/config/network && uci commit network
    /etc/init.d/dnsmasq restart >/dev/null 2>&1 || true
    date > "$REV"
  fi
) >/dev/null 2>&1 &
echo "{\"ok\":true,\"token\":\"$TOKEN\",\"windowSeconds\":$WINDOW}"
exit 0
