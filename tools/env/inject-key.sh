#!/bin/bash
export HOME=/home/charleschan
A=/home/charleschan/k30repo/artifacts/lmi-p1/known-good-kernel/lmi-p1-known-good-kernel.rsa.pub
K=/home/charleschan/.local/var/pmbootstrap/config_apk_keys
sudo cp -f "$A" "$K"/lmi-p1-known-good-kernel.rsa.pub && echo "host key dir OK"
for d in /home/charleschan/.local/var/pmbootstrap/chroot_*/etc/apk/keys; do
  [ -d "$d" ] || continue
  sudo cp -f "$A" "$d"/lmi-p1-known-good-kernel.rsa.pub && echo "injected: $d"
done
ls /home/charleschan/.local/var/pmbootstrap/ | grep chroot
