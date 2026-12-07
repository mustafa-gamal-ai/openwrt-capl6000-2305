#!/bin/sh
# Router+ : تأكيد التغيير داخل نافذة التأكيد. بيكتب ملف التأكيد اللي الحارس بيدور عليه.
case "$1" in ''|*[!a-f0-9]*) echo '{"ok":false,"code":"BAD_TOKEN"}'; exit 2 ;; esac
umask 077
date > "/tmp/.rp-net-$1.ok"
echo '{"ok":true}'
