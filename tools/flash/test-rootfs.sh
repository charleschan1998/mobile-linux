#!/bin/bash
# ============================================================================
# 真机前验证：在 WSL 里用 qemu-user 模拟 aarch64，chroot 进真实 rootfs，
# 执行 boot-safe.img 里那份 .lmi-setup.sh，然后检查它到底改对了什么。
# 全程只操作 /tmp 里的临时副本，不碰 images/ 下的任何原文件。
# ============================================================================
set -u
W=/mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45
GZ="$W/images/rootfs-p2.img.gz"
SETUP="$W/.verify/setup.sh"
IMG=/tmp/lmi-rtest.img
MNT=/mnt/lmi-rtest

echo "=== 0. 准备 ==="
[ -f "$SETUP" ] || { echo "缺 $SETUP"; exit 1; }
[ -f "$GZ" ]    || { echo "缺 $GZ"; exit 1; }

# 清理上一次
umount "$MNT/dev/pts" 2>/dev/null
umount "$MNT/dev" 2>/dev/null
umount "$MNT/proc" 2>/dev/null
umount "$MNT/sys" 2>/dev/null
umount "$MNT" 2>/dev/null
rm -rf "$MNT"; mkdir -p "$MNT"

if [ ! -f "$IMG" ]; then
    echo "  解压 rootfs（937MiB，约 10s）…"
    gunzip -c "$GZ" > "$IMG" || exit 1
fi
echo "  副本 $IMG  $(stat -c %s "$IMG") 字节"

mount -o loop,rw "$IMG" "$MNT" || { echo "挂载失败"; exit 1; }
echo "  挂载 OK"

echo "=== 1. 记录改动前状态 ==="
echo -n "  fstab /boot: "; grep -c '^[^#].*/boot' "$MNT/etc/fstab" 2>/dev/null || echo 0
echo -n "  root authorized_keys: "; [ -f "$MNT/root/.ssh/authorized_keys" ] && echo 存在 || echo 不存在
echo -n "  charleschan authorized_keys: "; [ -f "$MNT/home/charleschan/.ssh/authorized_keys" ] && echo 存在 || echo 不存在
echo -n "  local.d 脚本: "; [ -f "$MNT/etc/local.d/lmi-usbnet.start" ] && echo 存在 || echo 不存在
echo -n "  NM 忽略 usb0: "; [ -f "$MNT/etc/NetworkManager/conf.d/99-ignore-usb0.conf" ] && echo 存在 || echo 不存在
echo -n "  dropbear host key: "; ls "$MNT/etc/dropbear/" 2>/dev/null | tr '\n' ' '; echo

echo "=== 2. 挂伪文件系统并放入自愈脚本 ==="
mount --bind /dev  "$MNT/dev"
mkdir -p "$MNT/dev/pts" "$MNT/proc" "$MNT/sys" "$MNT/run"
mount --bind /proc "$MNT/proc"
mount --bind /sys  "$MNT/sys"
cp "$SETUP" "$MNT/.lmi-setup.sh"
chmod 755 "$MNT/.lmi-setup.sh"
echo "  就绪（qemu-aarch64 binfmt 已注册）"

echo "=== 3. chroot 执行自愈脚本 ==="
chroot "$MNT" /.lmi-setup.sh
echo "  chroot 退出码 = $?"

echo "=== 4. 检查改动后状态 ==="
echo "--- fstab ---"
grep -n 'boot' "$MNT/etc/fstab"
echo "--- authorized_keys ---"
ls -l "$MNT/root/.ssh/authorized_keys" "$MNT/home/charleschan/.ssh/authorized_keys" 2>&1
echo "--- root 内容 ---"; cat "$MNT/root/.ssh/authorized_keys" 2>/dev/null
echo "--- charleschan 内容 ---"; cat "$MNT/home/charleschan/.ssh/authorized_keys" 2>/dev/null
echo "--- 权限与属主 ---"
stat -c '%a %U:%G %n' "$MNT/root/.ssh" "$MNT/root/.ssh/authorized_keys" \
      "$MNT/home/charleschan/.ssh" "$MNT/home/charleschan/.ssh/authorized_keys" 2>&1
echo "--- local.d ---"
ls -l "$MNT/etc/local.d/"
echo "--- local.d 脚本语法 ---"
busybox ash -n "$MNT/etc/local.d/lmi-usbnet.start" && echo "  语法 OK" || echo "  语法 FAIL"
echo "--- NM 配置 ---"
cat "$MNT/etc/NetworkManager/conf.d/99-ignore-usb0.conf" 2>&1
echo "--- unudhcpd.usb0 ---"
cat "$MNT/etc/conf.d/unudhcpd.usb0" 2>&1
echo "--- dropbear host key ---"
ls -l "$MNT/etc/dropbear/" 2>&1

echo "=== 5. 幂等性：再跑一遍，不应产生重复行 ==="
chroot "$MNT" /.lmi-setup.sh > /tmp/lmi-setup-2.log 2>&1
echo "  第二次退出码 = $?"
echo -n "  root authorized_keys 行数: "; wc -l < "$MNT/root/.ssh/authorized_keys"
echo -n "  charleschan authorized_keys 行数: "; wc -l < "$MNT/home/charleschan/.ssh/authorized_keys"
echo -n "  fstab 里 /boot 注释行数: "; grep -c '^#.*/boot' "$MNT/etc/fstab"

echo "=== 6. 清理 ==="
if [ -f "$MNT/run/dropbear.pid" ]; then
    kill "$(cat "$MNT/run/dropbear.pid")" 2>/dev/null && echo "  已结束 dropbear"
fi
if [ -f "$MNT/run/sshd.pid" ]; then
    kill "$(cat "$MNT/run/sshd.pid")" 2>/dev/null && echo "  已结束 sshd"
fi
umount "$MNT/proc" 2>/dev/null
umount "$MNT/sys"  2>/dev/null
umount "$MNT/dev"  2>/dev/null
umount "$MNT"      2>/dev/null
echo "  已卸载（副本保留在 $IMG，下次复用）"
echo "=== 完成 ==="
