#!/bin/bash
# 诊断：先确认 fastboot，再零写入 RAM 启动原厂 boot.img，观察 USB 是否枚举
set -u
cd /c/Users/85254/WorkBuddy/2026-12-09-20-01-45
FB="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
echo "=== 等待 fastboot（最多 3 分钟）==="
for i in $(seq 1 60); do
  out=$("$FB" devices 2>/dev/null | tr -d '\r')
  if [ -n "$out" ]; then echo "OK: $out"; break; fi
  sleep 3
  [ "$i" = "60" ] && { echo "TIMEOUT"; exit 1; }
done
echo "=== getvar ==="
"$FB" getvar product 2>&1 | head -2
"$FB" getvar unlocked 2>&1 | head -2
"$FB" getvar current-slot 2>&1 | head -2
echo "=== RAM 启动原厂 boot（零写入）==="
"$FB" boot backup/boot-android-original.img 2>&1
echo "TRIAGE_STARTED"
