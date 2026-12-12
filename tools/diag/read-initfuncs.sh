#!/bin/bash
export HOME=/home/charleschan
R=/home/charleschan/.local/var/pmbootstrap/chroot_rootfs_xiaomi-lmi
F=$R/usr/share/initramfs/init_functions.sh
echo "=== 文件行数 ==="
sudo wc -l "$F"
echo
echo "=== USB / 网络相关片段 ==="
sudo grep -nE "usb|rndis|172\.16|udhcpd|telnet" "$F" | head -40
echo
echo "=== root 查找 / loop 相关片段 ==="
sudo grep -nE "loop|partx|partlabel|pmos_root|find_root|mount_root" "$F" | head -40
