#!/bin/sh
# Router+ : هل الحارس رجّع الإعداد القديم؟ بيطبع reverted أو pending.
case "$1" in ''|*[!a-f0-9]*) echo pending; exit 2 ;; esac
[ -f "/tmp/.rp-net-$1.reverted" ] && echo reverted || echo pending
