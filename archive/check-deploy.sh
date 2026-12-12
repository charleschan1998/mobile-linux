#!/bin/bash
export HOME=/home/charleschan
R=/home/charleschan/.local/var/pmbootstrap/chroot_rootfs_xiaomi-lmi
sudo chroot "$R" /bin/sh -c '
echo "=== 工具 ==="
command -v boot-deploy || echo "no boot-deploy"
command -v mkbootimg || echo "no mkbootimg"
echo "=== boot-deploy 配置 ==="
ls -l /etc/boot-deploy.conf 2>/dev/null && cat /etc/boot-deploy.conf
echo "=== init_2nd 关键尾部 ==="
grep -n "switch_root\|mount_root_partition\|jump_init_2nd\|fail_halt_boot" /init_2nd.sh 2>/dev/null | head -10
'
