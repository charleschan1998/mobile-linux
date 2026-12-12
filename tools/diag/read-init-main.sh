#!/bin/bash
export HOME=/home/charleschan
R=/home/charleschan/.local/var/pmbootstrap/chroot_rootfs_xiaomi-lmi/usr/share/initramfs
echo "=== 目录结构 ==="
sudo find "$R" -maxdepth 2 -type f | head -40
echo
echo "=== 主 init 是哪个 ==="
sudo ls -la "$R/dirs" "$R/files" 2>/dev/null
echo
echo "=== /init 模板（前 80 行）==="
for c in "$R/init" "$R/init.sh" "$R/dirs/init" "$R/files/init"; do
  [ -f "$c" ] && { echo "--- $c ---"; sudo sed -n '1,90p' "$c"; break; }
done
