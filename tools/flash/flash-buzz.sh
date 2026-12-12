#!/bin/bash
set -u
cd /c/Users/85254/WorkBuddy/2026-12-09-20-01-45
FB="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
echo "=== 等待 fastboot（最多 4 分钟）==="
for i in $(seq 1 80); do
  out=$("$FB" devices 2>/dev/null | tr -d '\r')
  if [ -n "$out" ]; then echo "OK($((i*3))s): $out"; break; fi
  sleep 3
  [ "$i" = "80" ] && { echo "TIMEOUT"; exit 1; }
done
echo "=== 刷入带心跳的 boot ==="
"$FB" flash boot images/boot-buzz.img 2>&1
echo "=== 重启 ==="
"$FB" reboot 2>&1
echo "REBOOT_SENT"
