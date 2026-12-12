#!/bin/bash
export HOME=/home/charleschan
R=/home/charleschan/.local/var/pmbootstrap/chroot_rootfs_xiaomi-lmi
X=/home/charleschan/initrd
echo "=== ls boot ==="
sudo ls -lh "$R/boot"
echo "=== 格式 ==="
sudo file "$R/boot/initramfs"
sudo od -An -tx1 -N6 "$R/boot/initramfs"
echo "=== 解包 ==="
sudo rm -rf "$X"
sudo mkdir -p "$X"
sudo sh -c "cd $X && (zcat $R/boot/initramfs 2>/dev/null || xz -dc $R/boot/initramfs 2>/dev/null || zstd -dc $R/boot/initramfs 2>/dev/null) | cpio -idm --quiet"
sudo chown -R charleschan:charleschan "$X"
echo "--- 顶层 ---"
ls "$X" | head -25
echo "--- 找 USB 网络相关 ---"
grep -rl "172.16.42\|usb0\|rndis" "$X" 2>/dev/null | head -8
echo "--- init 前 40 行 ---"
sed -n '1,40p' "$X/init" 2>/dev/null
