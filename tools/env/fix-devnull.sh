#!/bin/bash
export HOME=/home/charleschan
W=/home/charleschan/.local/var/pmbootstrap
REF=$W/chroot_native/dev
for c in chroot_buildroot_aarch64 chroot_pmaports_aarch64 chroot_rootfs_aarch64; do
  D=$W/$c/dev
  [ -d "$D" ] || { echo "skip $c (no dev dir)"; continue; }
  echo "=== $c/dev 现有 ==="
  sudo ls -la "$D" | awk 'NR>3 {print $1, $5, $6, $NF}' | head -12
  for n in null zero full random urandom tty console ptmx; do
    if [ ! -e "$D/$n" ]; then
      if [ -e "$REF/$n" ]; then
        sudo cp -a "$REF/$n" "$D/$n" && echo "  + copied $n"
      fi
    fi
  done
  echo "--- 补齐后 ---"
  sudo ls -la "$D/null" "$D/tty" 2>&1 | head -3
done
