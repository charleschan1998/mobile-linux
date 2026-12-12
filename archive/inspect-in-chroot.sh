#!/bin/bash
export HOME=/home/charleschan
R=/home/charleschan/.local/var/pmbootstrap/chroot_rootfs_xiaomi-lmi
sudo chroot "$R" /bin/sh -c '
set -e
echo "=== boot 目录 ==="
ls -l /boot
echo "=== 解包 initramfs ==="
rm -rf /tmp/ird && mkdir -p /tmp/ird
cd /tmp/ird
zstd -dc /boot/initramfs | cpio -idm --quiet 2>/dev/null || true
echo "顶层条目数: $(ls | wc -l)"
ls | head -20
echo "=== 震动工具 ==="
ls -l /tmp/ird/bin/beebzzr /tmp/ird/usr/bin/beebzzr 2>/dev/null || echo "initramfs 内无独立 beebzzr"
ls -l /usr/bin/beebzzr 2>/dev/null || echo "rootfs 内无 beebzzr"
echo "=== init.sh 是否存在 ==="
ls -l /tmp/ird/init /tmp/ird/init.sh 2>/dev/null
echo "=== boot-deploy / mkbootimg ==="
command -v boot-deploy mkbootimg 2>/dev/null
'
