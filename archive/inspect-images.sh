#!/bin/bash
export HOME=/home/charleschan
D=/mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45/images
W=/home/charleschan/.local/var/pmbootstrap
echo "=== images ==="
ls -lh "$D"
echo
for f in "$D"/*.img; do
  echo "--- $(basename "$f") ---"
  file "$f"
  od -An -tx1 -N16 "$f" | head -1
  echo -n "partition table? "; od -An -c -N8 -j $((512-8)) "$f" 2>/dev/null | head -1
done
echo
echo "=== rootfs chroot /boot ==="
sudo ls -lh "$W/chroot_rootfs_xiaomi-lmi/boot" 2>&1
echo
echo "=== 该 boot.img 的魔数 ==="
sudo od -An -c -N8 "$W/chroot_rootfs_xiaomi-lmi/boot/boot.img" 2>&1
