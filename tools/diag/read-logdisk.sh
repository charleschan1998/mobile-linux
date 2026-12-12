#!/bin/bash
export HOME=/home/charleschan
R=/home/charleschan/.local/var/pmbootstrap/chroot_rootfs_xiaomi-lmi
F=$R/usr/share/initramfs/init_functions.sh
echo "=== 日志/大容量存储相关（1300-1442）==="
sudo sed -n '1300,1442p' "$F"
