#!/bin/bash
export HOME=/home/charleschan
W=/home/charleschan/.local/var/pmbootstrap
echo "=== config_abuild 内容 ==="
cat "$W/config_abuild/abuild.conf"
for c in chroot_native chroot_buildroot_aarch64; do
  echo "=== $c /home/pmos ==="
  sudo ls -la "$W/$c/home/pmos" 2>&1 | head -6
  sudo sh -c "mkdir -p '$W/$c/home/pmos' && ln -sfn /mnt/pmbootstrap/abuild-config '$W/$c/home/pmos/.abuild'"
  sudo chown -h 12345:12345 "$W/$c/home/pmos/.abuild" 2>/dev/null
  sudo ls -la "$W/$c/home/pmos/.abuild" 2>&1
done
