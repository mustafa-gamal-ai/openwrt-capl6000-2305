#!/bin/sh
# Router+ : DHCP leases for the device picker. READ ONLY: nothing here writes a config or restarts a service.
# Output is ONE line of JSON: {"summary":{...},"leases":[...],"bad":[...]}
# Every device-supplied value is escaped; a row that cannot be parsed is dropped and counted, never aborting the run;
# a number that cannot actually be known (the association time) is omitted instead of guessed.
LEASES=${RP_DHCP_LEASES:-/tmp/dhcp.leases}
NOW=$(date +%s 2>/dev/null) || NOW=0
case "$NOW" in ''|*[!0-9]*) NOW=0 ;; esac

json_escape() {
  printf '%s' "$1" | tr -d '\000-\037\177' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

# Lowercase colon form, which is what RADIUS expects. Anything that is not six octets is refused, not passed on.
norm_mac() {
  m=$(printf '%s' "$1" | tr 'A-Z' 'a-z' | tr '-' ':')
  case "$m" in
    [0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f])
      printf '%s' "$m" ;;
    *) return 1 ;;
  esac
}

ipv4_ok() {
  case "$1" in
    *[!0-9.]*|.*|*.|*..*) return 1 ;;
    *.*.*.*) return 0 ;;
    *) return 1 ;;
  esac
}

human() {
  s=$1; d=$((s / 86400)); s=$((s % 86400)); h=$((s / 3600)); s=$((s % 3600))
  m=$((s / 60)); s=$((s % 60)); out=""
  [ "$d" -gt 0 ] && out="${d}d "
  [ "$h" -gt 0 ] && out="${out}${h}h "
  [ "$m" -gt 0 ] && out="${out}${m}m "
  # Trailing zeros are noise: "12h", not "12h 0s".
  if [ "$s" -gt 0 ] || [ -z "$out" ]; then out="${out}${s}s"; fi
  printf '%s' "${out% }"
}

# UCI leasetime in seconds. Unknown shapes fall back to the dnsmasq default instead of doing arithmetic on a word.
lease_duration() {
  lt=$(uci -q get dhcp.lan.leasetime 2>/dev/null)
  case "$lt" in
    ''|infinite) printf '0'; return 0 ;;
    *d) n=${lt%d}; f=86400 ;;
    *h) n=${lt%h}; f=3600 ;;
    *m) n=${lt%m}; f=60 ;;
    *) n=$lt; f=1 ;;
  esac
  case "$n" in ''|*[!0-9]*) printf '43200' ;; *) printf '%s' $((n * f)) ;; esac
}

# Real association time from hostapd over ubus. Expiry minus the configured lease time is NOT that number: it is wrong
# after a renew and wrong when the leasetime changed since the lease was issued.
assoc_seconds() {
  want=$1
  for obj in $(ubus list 'hostapd.*' 2>/dev/null); do
    out=$(ubus call "$obj" get_clients 2>/dev/null) || continue
    body=$(printf '%s' "$out" | tr -d ' \n' | sed -n "s/.*\"$want\":{\([^}]*\)}.*/\1/p")
    [ -n "$body" ] || continue
    t=$(printf '%s' "$body" | sed -n 's/.*"connected_time":\([0-9][0-9]*\).*/\1/p')
    [ -n "$t" ] && { printf '%s' "$t"; return 0; }
  done
  return 1
}

DUR=$(lease_duration)
leases=''; bad=''; taken=0; skipped=0; lineno=0

if [ -r "$LEASES" ]; then
  while read -r expiry mac ip host rest; do
    lineno=$((lineno + 1))
    [ -n "$expiry" ] || continue
    case "$expiry" in
      *[!0-9]*) skipped=$((skipped + 1)); bad="$bad${bad:+,}{\"line\":$lineno,\"reason\":\"expiry\"}"; continue ;;
    esac
    nm=$(norm_mac "$mac") || { skipped=$((skipped + 1)); bad="$bad${bad:+,}{\"line\":$lineno,\"reason\":\"mac\"}"; continue; }
    ipv4_ok "$ip" || { skipped=$((skipped + 1)); bad="$bad${bad:+,}{\"line\":$lineno,\"reason\":\"ip\"}"; continue; }
    case "$host" in ''|'*') hostj=null ;; *) hostj="\"$(json_escape "$host")\"" ;; esac

    if [ "$expiry" -gt 0 ] && [ "$NOW" -gt 0 ]; then
      exp=$((expiry - NOW)); [ "$exp" -lt 0 ] && exp=0
      expj=$exp; exphr="\"$(human "$exp")\""
    else
      expj=null; exphr=null
    fi

    connj=''; online=false
    if conn=$(assoc_seconds "$nm"); then
      online=true
      connj=",\"conn_for_s\":$conn,\"conn_for_hr\":\"$(human "$conn")\""
    fi

    taken=$((taken + 1))
    leases="$leases${leases:+,}{\"ip\":\"$ip\",\"host\":$hostj,\"mac\":\"$nm\",\"online\":$online,\"exp_in_s\":$expj,\"exp_in_hr\":$exphr$connj}"
  done < "$LEASES"
fi

start=$(uci -q get dhcp.lan.start 2>/dev/null)
limit=$(uci -q get dhcp.lan.limit 2>/dev/null)
case "$start$limit" in
  ''|*[!0-9]*) mode='static-only'; total=null; remain=null ;;
  *) mode='dhcp-pool'; total=$limit; remain=$((limit - taken)); [ "$remain" -lt 0 ] && remain=0 ;;
esac

printf '{"summary":{"mode":"%s","total_ips":%s,"taken_ips":%s,"remain_ips":%s,"lease_duration_s":%s,"lease_duration_hr":"%s","skipped_rows":%s},"leases":[%s],"bad":[%s]}\n' \
  "$mode" "$total" "$taken" "$remain" "$DUR" "$(human "$DUR")" "$skipped" "$leases" "$bad"
