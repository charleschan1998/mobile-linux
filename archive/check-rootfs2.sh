#!/bin/bash
# 核查"真正被改过的那份 rootfs"（pmbootstrap chroot）的 SSH 运行条件
R=/home/charleschan/.local/var/pmbootstrap/chroot_rootfs_xiaomi-lmi

echo "=== 关键 applet ==="
for a in ash chroot awk pidof killall ss netstat id chmod chown mkdir; do
    found=""
    for d in /usr/bin /usr/sbin /bin /sbin; do
        if [ -e "$R$d/$a" ]; then found="$d/$a"; break; fi
    done
    if [ -n "$found" ]; then printf '  OK  %-10s -> %s\n' "$a" "$found"
    else printf '  --  %-10s 缺失\n' "$a"; fi
done

echo "=== authorized_keys ==="
ls -l "$R/root/.ssh/authorized_keys" "$R/home/charleschan/.ssh/authorized_keys" 2>&1
echo "--- root 内容 ---"; cat "$R/root/.ssh/authorized_keys" 2>/dev/null
echo "--- charleschan 内容 ---"; cat "$R/home/charleschan/.ssh/authorized_keys" 2>/dev/null

echo "=== dropbear host key ==="
ls -a "$R/etc/dropbear" 2>&1 | tr '\n' ' '; echo
echo "=== /etc/conf.d/dropbear ==="
cat "$R/etc/conf.d/dropbear" 2>/dev/null | grep -vE '^#|^$'

echo "=== fstab ==="
grep -vE '^#|^$' "$R/etc/fstab"

echo "=== local.d ==="
ls -l "$R/etc/local.d/" 2>&1
echo "=== lmi-usbnet.start 内容 ==="
cat "$R/etc/local.d/lmi-usbnet.start" 2>/dev/null

echo "=== unudhcpd.usb0 ==="
cat "$R/etc/conf.d/unudhcpd.usb0" 2>/dev/null

echo "=== NetworkManager 忽略 usb0 ==="
cat "$R/etc/NetworkManager/conf.d/99-ignore-usb0.conf" 2>/dev/null

echo "=== sshd runlevel ==="
ls "$R/etc/runlevels/default/" 2>/dev/null | tr '\n' ' '; echo

echo "=== passwd charleschan ==="
grep -E '^charleschan|^root' "$R/etc/passwd"
