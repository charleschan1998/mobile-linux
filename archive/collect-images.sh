#!/bin/bash
# 构建完成后：把 boot.img / root.img 拷到 Windows 侧
export HOME=/home/charleschan
S=/home/charleschan/.local/var/pmbootstrap/chroot_native/home/pmos/rootfs
D=/mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45/images
mkdir -p "$D"
echo "=== chroot rootfs dir ==="
sudo ls -lh "$S" 2>&1 | head -20
echo "=== copy ==="
for f in "$S"/*.img; do
  [ -e "$f" ] || continue
  sudo cp -f "$f" "$D"/ && echo "copied $(basename "$f")"
done
ls -lh "$D" 2>&1
