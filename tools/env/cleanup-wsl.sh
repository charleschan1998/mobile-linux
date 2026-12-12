#!/bin/bash
export HOME=/home/charleschan
echo "=== 杀死遗留 apk/pmbootstrap 进程 ==="
sudo pkill -9 -f apk.static 2>/dev/null
sudo pkill -9 -f "pmbootstrap.py" 2>/dev/null
sudo pkill -9 -f "abuild" 2>/dev/null
sleep 1
ps -eo pid,args | grep -E "apk.static|pmbootstrap.py" | grep -v grep | cut -c1-100
echo "=== 卸载 chroot 挂载 ==="
sudo umount -R -l /home/charleschan/.local/var/pmbootstrap/chroot_native/proc 2>/dev/null
sudo umount -R -l /home/charleschan/.local/var/pmbootstrap/chroot_native/dev 2>/dev/null
for m in $(mount | awk '/pmbootstrap/ {print $3}' | sort -r); do
  sudo umount -l "$m" 2>/dev/null && echo "umounted $m"
done
echo "=== 剩余挂载 ==="
mount | grep -c pmbootstrap
echo "=== pmbootstrap shutdown -p ==="
cd /home/charleschan/pmbootstrap && ./pmbootstrap.py shutdown -p 2>&1 | tail -5
echo "=== dio 后的挂载数 ==="
mount | grep -c pmbootstrap
