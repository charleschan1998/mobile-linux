#!/bin/bash
set -u
cd /c/Users/85254/WorkBuddy/2026-12-09-20-01-45
FB="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
echo "=== 等待 fastboot（最多 5 分钟）==="
for i in $(seq 1 100); do
  out=$("$FB" devices 2>/dev/null | tr -d '\r')
  if [ -n "$out" ]; then echo "OK($((i*3))s): $out"; break; fi
  sleep 3
  [ "$i" = "100" ] && { echo "TIMEOUT"; exit 1; }
done
echo "=== 1) 恢复原厂 boot ==="
"$FB" flash boot backup/boot-android-original.img 2>&1
echo "=== 2) 清 userdata（让 MIUI 自己格式化）==="
"$FB" erase userdata 2>&1
echo "=== 3) 重启到系统 ==="
"$FB" reboot 2>&1
echo "BASELINE_REBOOT_SENT"
