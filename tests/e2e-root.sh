#!/bin/bash
# e2e test for kilat v3 tun mode (runs as root via admin prompt)
L="$HOME"/workspace/kilat/singbox/e2e.log
export KITAT_DIR="$HOME"/.config/kilat
WL="$HOME"/workspace/kilat/kilat

: > "$L"
{
  echo "=== kilat up (tun default, as root) ==="
  "$WL" up
  echo "up_exit=$?"
  sleep 2
  echo "=== trace (system-wide, plain curl — no proxy flags) ==="
  curl -sS --max-time 12 https://www.cloudflare.com/cdn-cgi/trace | grep -E '^(ip|warp|colo|loc)='
  echo "=== ping 1.1.1.1 ==="
  ping -c 2 -t 5 1.1.1.1
  echo "=== dig @1.1.1.1 (DNS through tunnel) ==="
  dig +time=3 +tries=1 @1.1.1.1 www.cloudflare.com A +short
  echo "=== state ==="
  "$WL" state
  echo "=== system DNS while up ==="
  networksetup -getdnsservers "Wi-Fi"
  echo "=== kilat down ==="
  "$WL" down
  echo "down_exit=$?"
  echo "=== routes after down ==="
  netstat -nr -f inet | head -6
  echo "=== system DNS after down ==="
  networksetup -getdnsservers "Wi-Fi"
  echo "=== leftover tun check (want 0) ==="
  ifconfig | grep -c "172.19.0.1" || true
} >> "$L" 2>&1
chmod 644 "$L"
exit 0
