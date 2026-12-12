#!/bin/bash
# 救援：把原厂 boot 刷回去（回 MIUI）
set -u
cd /c/Users/85254/WorkBuddy/2026-12-09-20-01-45
FB="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
echo "=== 设备 ==="
"$FB" devices
echo "=== 恢复原厂 boot ==="
"$FB" flash boot backup/boot-android-original.img 2>&1
"$FB" reboot 2>&1
echo "RESCUE_DONE"
