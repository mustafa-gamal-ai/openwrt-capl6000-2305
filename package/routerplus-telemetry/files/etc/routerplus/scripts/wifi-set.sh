#!/bin/sh
# Router+ : تغيير إعدادات الواي فاي مع نافذة تأكيد.
# القيم بتيجي من ملف معطيات (أول وسيط) عشان المفتاح مايظهرش في أي وسيط أو سجل.
# الملف ممكن يحتوي أكتر من قسم، كل قسم بيبدأ بـ section= وينتهي بسطر -- ، وكلهم بيتطبقوا مع بعض أو مفيش حاجة بتتطبق.
# بينسخ الإعداد أولاً، يطبّق، يعيد التحميل، ويشغّل حارس يرجّع النسخة القديمة لو التأكيد ما وصلش.
P="$1"
[ -f "$P" ] || { echo '{"ok":false,"code":"NO_PARAMS"}'; exit 2; }
get() { sed -n "s/^$1=//p" "$P" | head -1; }
WINDOW=$(get window); TOKEN=$(get token)
case "$TOKEN" in ''|*[!a-f0-9]*) echo '{"ok":false,"code":"BAD_TOKEN"}'; exit 2 ;; esac
case "$WINDOW" in ''|*[!0-9]*) WINDOW=90 ;; esac

STAMP=$(date "+%Y%m%d-%H%M%S")
BK="/root/routerplus-network-backup/$STAMP"
mkdir -p "$BK" || { echo '{"ok":false,"code":"BACKUP_FAILED"}'; exit 3; }
cp -p /etc/config/wireless "$BK/wireless" 2>/dev/null || { echo '{"ok":false,"code":"BACKUP_FAILED"}'; exit 3; }

SECTION=; SSID=; KEY=; ENC=; HIDDEN=; CHANNEL=; COUNT=0
apply_block() {
  [ -n "$SECTION" ] || return 0
  case "$SECTION" in *[!A-Za-z0-9_]*) echo '{"ok":false,"code":"BAD_SECTION"}'; exit 2 ;; esac
  [ -n "$SSID" ] && uci set "wireless.$SECTION.ssid=$SSID"
  [ -n "$ENC" ] && uci set "wireless.$SECTION.encryption=$ENC"
  [ "$ENC" = none ] && uci -q delete "wireless.$SECTION.key" 2>/dev/null
  [ -n "$KEY" ] && uci set "wireless.$SECTION.key=$KEY"
  [ -n "$HIDDEN" ] && uci set "wireless.$SECTION.hidden=$HIDDEN"
  [ -n "$CHANNEL" ] && uci set "wireless.$SECTION.channel=$CHANNEL"
  COUNT=$((COUNT + 1))
  SECTION=; SSID=; KEY=; ENC=; HIDDEN=; CHANNEL=
}
while IFS= read -r line; do
  case "$line" in
    --) apply_block ;;
    section=*) SECTION=${line#section=} ;;
    ssid=*) SSID=${line#ssid=} ;;
    key=*) KEY=${line#key=} ;;
    encryption=*) ENC=${line#encryption=} ;;
    hidden=*) HIDDEN=${line#hidden=} ;;
    channel=*) CHANNEL=${line#channel=} ;;
  esac
done < "$P"
apply_block
[ "$COUNT" -gt 0 ] || { echo '{"ok":false,"code":"NO_CHANGES"}'; exit 2; }

uci commit wireless || { uci revert wireless 2>/dev/null; echo '{"ok":false,"code":"COMMIT_FAILED"}'; exit 4; }
wifi reload >/dev/null 2>&1 || true

MARK="/tmp/.rp-net-$TOKEN.ok"
REV="/tmp/.rp-net-$TOKEN.reverted"
rm -f "$MARK" "$REV"
# الحارس: لو مفيش تأكيد خلال النافذة، نرجّع النسخة القديمة ونعيد التحميل.
(
  sleep "$WINDOW"
  if [ ! -f "$MARK" ]; then
    cp -p "$BK/wireless" /etc/config/wireless
    uci commit wireless
    wifi reload >/dev/null 2>&1 || true
    date > "$REV"
  fi
) >/dev/null 2>&1 &
echo "{\"ok\":true,\"token\":\"$TOKEN\",\"windowSeconds\":$WINDOW,\"sections\":$COUNT}"
exit 0
