#!/bin/bash
export HOME=/home/charleschan
W=/home/charleschan/.local/var/pmbootstrap
R=$W/chroot_rootfs_xiaomi-lmi
X=/home/charleschan/initrd
echo "=== initramfs 里与 usb/网络相关的脚本 ==="
sudo rm -rf "$X"; sudo mkdir -p "$X"
cd "$X" || exit 1
sudo sh -c "zcat '$R/boot/initramfs' 2>/dev/null | cpio -idm --quiet" 2>/dev/null || \
sudo sh -c "xz -dc '$R/boot/initramfs' 2>/dev/null | cpio -idm --quiet" 2>/dev/null || \
sudo sh -c "unzstd -c '$R/boot/initramfs' 2>/dev/null | cpio -idm --quiet" 2>/dev/null
sudo chown -R charleschan:charleschan "$X"
echo "--- 顶层 ---"; ls "$X" | head -20
echo "--- init ---"; sed -n '1,60p' "$X/init" 2>/dev/null
echo "--- usb 相关 ---"
grep -rl "usb0\|rndis\|RNDIS\|172.16.42" "$X" 2>/dev/null | head -10
echo "--- 是否有 telnetd/sshd ---"
ls "$X"/usr/sbin 2>/dev/null | head -20
