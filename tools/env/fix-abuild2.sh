#!/bin/bash
export HOME=/home/charleschan
W=/home/charleschan/.local/var/pmbootstrap
echo "=== buildroot 的 /mnt/pmbootstrap 内容 ==="
sudo ls -la "$W/chroot_buildroot_aarch64/mnt/pmbootstrap" 2>&1 | head -12
for c in chroot_native chroot_buildroot_aarch64; do
  H="$W/$c/home/pmos"
  echo "=== $c: 用真实文件替换 .abuild 符号链接 ==="
  sudo rm -f "$H/.abuild"
  sudo mkdir -p "$H/.abuild"
  sudo cp -f "$W/config_abuild/abuild.conf" "$H/.abuild/abuild.conf"
  sudo cp -f "$W"/config_abuild/*.rsa     "$H/.abuild/" 2>/dev/null
  sudo cp -f "$W"/config_abuild/*.rsa.pub "$H/.abuild/" 2>/dev/null
  sudo chown -R 12345:12345 "$H/.abuild"
  sudo chmod 700 "$H/.abuild"
  sudo chmod 600 "$H"/.abuild/*.rsa
  sudo chmod 644 "$H"/.abuild/*.pub "$H/.abuild/abuild.conf"
  sudo ls -la "$H/.abuild"
done
