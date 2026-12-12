#!/bin/bash
export HOME=/home/charleschan
P=/home/charleschan/.local/var/pmbootstrap/cache_git/pmaports/device/downstream/linux-xiaomi-lmi/config-xiaomi-lmi.aarch64
R=/home/charleschan/.local/var/pmbootstrap/chroot_rootfs_xiaomi-lmi
echo "=== 内核 USB gadget 相关配置 ==="
grep -E "CONFIG_USB_(GADGET|CONFIGFS|ETH|RNDIS|F_RNDIS|F_ECM|F_SERIAL|F_ACM|LIBCOMPOSITE|DUMMY_HCD)" "$P" 2>/dev/null
echo
echo "=== 内核 loop / 分区扫描 ==="
grep -E "^CONFIG_BLK_DEV_LOOP|^CONFIG_EXT4_FS=|^CONFIG_EXT2_FS=|CONFIG_PARTITION_ADVANCED" "$P" 2>/dev/null
echo
echo "=== rootfs 里的 initramfs 脚本位置 ==="
sudo ls "$R/usr/share/postmarketos-initramfs/" 2>/dev/null | head -20
sudo ls "$R/usr/share/mkinitfs/" 2>/dev/null | head -20
echo
echo "=== 找 usb 相关 initramfs 源 ==="
sudo grep -rl "usb0\|172\.16\.42\|rndis" "$R/usr/share" 2>/dev/null | head -10
