#!/bin/bash
export HOME=/home/charleschan
cd /home/charleschan/pmbootstrap || exit 1
echo "=== mounts inside chroot_native (host view) ==="
mount | grep pmbootstrap | head -20
echo "=== chroot ls /mnt ==="
sudo chroot /home/charleschan/.local/var/pmbootstrap/chroot_native /bin/sh -c 'ls -la /mnt 2>&1; echo "---"; ls /mnt/pmbootstrap 2>&1; echo "--- devnull ---"; ls -la /dev/null 2>&1' 2>&1
