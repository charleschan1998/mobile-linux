#!/bin/bash
export HOME=/home/charleschan
R=/home/charleschan/.local/var/pmbootstrap/chroot_rootfs_xiaomi-lmi
echo "=== 用户 ==="
sudo grep -E "^charleschan" "$R/etc/passwd"
echo "=== sshd runlevel ==="
sudo ls -l "$R/etc/runlevels/default/" 2>/dev/null | awk '{print $9}' | tr '\n' ' '
echo
echo "=== sshd 配置关键项 ==="
sudo grep -E "^(PermitRootLogin|PasswordAuthentication|Port)" "$R/etc/ssh/sshd_config" 2>/dev/null
echo "=== usb 网络相关文件 ==="
sudo grep -rl "172\.16\.42" "$R/etc" 2>/dev/null | head -10
echo "=== init.d 列表 ==="
sudo ls "$R/etc/init.d/" | tr '\n' ' '
echo
echo "=== 默认 runlevel 里 usb/tether ==="
sudo ls "$R/etc/runlevels/"*/ 2>/dev/null | grep -i "usb\|tether\|network" | head
echo "=== NetworkManager? ==="
sudo ls "$R/etc/NetworkManager/system-connections/" 2>/dev/null | head
echo "=== 内核模块 usb gadget 配置 ==="
sudo grep -rE "g_ether|rndis|usb_f_rndis" "$R/etc/modules" "$R/etc/modprobe.d" 2>/dev/null | head
