#!/bin/bash
export HOME=/home/charleschan
R=/home/charleschan/.local/var/pmbootstrap/chroot_rootfs_xiaomi-lmi
X=/home/charleschan/initrd
sudo rm -rf "$X"; sudo mkdir -p "$X"
sudo sh -c "zstd -dc '$R/boot/initramfs' > /tmp/initrd.cpio"
sudo chmod 644 /tmp/initrd.cpio
ls -lh /tmp/initrd.cpio
cd "$X" || exit 1
cpio -idm --quiet < /tmp/initrd.cpio 2>&1 | head -3
sudo chown -R charleschan:charleschan "$X"
echo "--- 顶层 ---"; ls "$X" | head -25
echo "--- 含 172.16.42 / usb0 的文件 ---"
grep -rl "172.16.42" "$X" 2>/dev/null | head -8
echo "--- init ---"; sed -n '1,45p' "$X/init" 2>/dev/null
