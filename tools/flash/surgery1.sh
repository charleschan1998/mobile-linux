#!/bin/bash
set -u
export HOME=/home/charleschan
R=/home/charleschan/.local/var/pmbootstrap/chroot_rootfs_xiaomi-lmi
X=/home/charleschan/ird_root
OUT=/mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45/images

echo "=== 1) root 解包 ==="
sudo rm -rf "$X"; sudo mkdir -p "$X"
zstd -dc "$R/boot/initramfs" > /home/charleschan/ird.cpio
cd "$X" || exit 1
sudo cpio -idm --quiet < /home/charleschan/ird.cpio
echo "条目数: $(sudo ls -A "$X" | wc -l)"
sudo ls -A "$X" | head -25
echo "=== dev 目录内容（确认有无设备节点）==="
sudo ls -la "$X/dev" 2>/dev/null | head -8
