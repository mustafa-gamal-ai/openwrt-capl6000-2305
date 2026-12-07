#!/bin/sh
# Router+ : قراءة إعدادات الواي فاي والـ DNS الحالية. لا تغيّر شيئًا ولا تطبع أي مفتاح.
# المفاتيح تُحذف من المخرجات، ويُطبع طول كل مفتاح فقط.
echo '@@UCI'
uci -q show wireless 2>/dev/null | grep -v '\.key=' || true
echo '@@KEYLEN'
for s in $(uci -q show wireless 2>/dev/null | sed -n 's/^wireless\.\([^.]*\)=wifi-iface$/\1/p'); do
  k=$(uci -q get "wireless.$s.key" 2>/dev/null)
  printf '%s=%s\n' "$s" "${#k}"
done
echo '@@UBUS'
ubus call network.wireless status 2>/dev/null || echo '{}'
echo '@@DNS_UCI'
uci -q show dhcp 2>/dev/null | grep -E '@dnsmasq\[[0-9]+\]\.(server|noresolv|resolvfile)' || true
echo '@@DNS_NET'
uci -q show network 2>/dev/null | grep -E '\.(peerdns|dns)=' || true
echo '@@RESOLV'
grep -E '^nameserver' /etc/resolv.conf 2>/dev/null || true
echo '@@WAN'
ubus call network.interface.wan status 2>/dev/null || echo '{}'
echo '@@END'
