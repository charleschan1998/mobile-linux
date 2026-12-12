#!/bin/bash
# 真刷：boot 分区 + userdata 分区
set -u
cd /c/Users/85254/WorkBuddy/2026-12-09-20-01-45
FB="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
echo "=== 设备 ==="
"$FB" devices
echo "=== 刷 boot（Android boot.img 51M）==="
"$FB" flash boot images/boot-android.img 2>&1
echo "=== 刷 userdata（GPT 镜像 1.4G，慢）==="
"$FB" flash userdata images/xiaomi-lmi.img 2>&1
echo "=== 重启 ==="
"$FB" reboot 2>&1
echo "FLASH_DONE"
