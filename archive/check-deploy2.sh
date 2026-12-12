#!/bin/bash
export HOME=/home/charleschan
R=/home/charleschan/.local/var/pmbootstrap/chroot_rootfs_xiaomi-lmi
echo "=== boot-deploy 前 50 行 ==="
sudo head -50 "$R/usr/sbin/boot-deploy"
echo "=== 找 mkbootimg ==="
sudo find "$R" -maxdepth 5 -name "mkbootimg*" 2>/dev/null | head
echo "=== boot-deploy 相关文件 ==="
sudo find "$R/usr" -maxdepth 3 -name "*boot-deploy*" 2>/dev/null | head
