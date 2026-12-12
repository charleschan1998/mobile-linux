#!/bin/bash
# ============================================================================
# 端到端验证：自愈配置跑完后，SSH 密钥登录到底能不能成功？
# 用 qemu-user 模拟 aarch64，在临时副本里起 dropbear，然后从 WSL 侧真连一次。
# ============================================================================
set -u
W=/mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45
IMG=/tmp/lmi-rtest.img
MNT=/mnt/lmi-rtest
KEY=/tmp/lmi_test_key
PORT=2222

echo "=== 0. 准备 ==="
umount "$MNT/dev/pts" 2>/dev/null; umount "$MNT/dev" 2>/dev/null
umount "$MNT/proc" 2>/dev/null; umount "$MNT/sys" 2>/dev/null
umount "$MNT" 2>/dev/null
mkdir -p "$MNT"
[ -f "$IMG" ] || { echo "缺 $IMG，请先跑 test-rootfs.sh"; exit 1; }
if mountpoint -q "$MNT"; then
    echo "  已挂载，复用"
else
    mount -o loop,rw "$IMG" "$MNT" || exit 1
    echo "  挂载 OK"
fi

cp "$W/.ssh/lmi_key" "$KEY"; chmod 600 "$KEY"
echo "  私钥已复制并 chmod 600"

mount --bind /dev "$MNT/dev"
mkdir -p "$MNT/dev/pts" "$MNT/proc" "$MNT/sys" "$MNT/run"
mount --bind /proc "$MNT/proc"
mount --bind /sys  "$MNT/sys"

echo "=== 1. 起 dropbear（用非 22 端口避免和 WSL 冲突）==="
pkill -f "dropbear.*-p $PORT" 2>/dev/null; sleep 1
chroot "$MNT" /usr/sbin/dropbear -R -p "$PORT" -P /run/db-test.pid 2>&1 | tail -3
sleep 2
if pgrep -f "dropbear.*-p $PORT" >/dev/null; then
    echo "  dropbear 已监听 :$PORT"
else
    echo "  !! dropbear 没起来"; umount "$MNT/proc" "$MNT/sys" "$MNT/dev" "$MNT" 2>/dev/null; exit 1
fi

echo "=== 2. 检查用户环境 ==="
echo -n "  charleschan home 权限: "; stat -c '%a %u:%g' "$MNT/home/charleschan"
echo -n "  shell: "; awk -F: '$1=="charleschan"{print $7}' "$MNT/etc/passwd"
echo -n "  authorized_keys: "; stat -c '%a %u:%g' "$MNT/home/charleschan/.ssh/authorized_keys"

echo "=== 3. 真连一次（charleschan）==="
ssh -i "$KEY" -p "$PORT" \
    -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    -o BatchMode=yes -o ConnectTimeout=10 -o IdentitiesOnly=yes \
    charleschan@127.0.0.1 'echo "  >>> 登录成功: $(id)"; echo "  >>> host: $(uname -a)"' 2>&1 | grep -v "Warning: Permanently added" | tail -6
RC1=${PIPESTATUS[0]}
echo "  ssh 退出码 = $RC1"

echo "=== 4. 真连一次（root）==="
ssh -i "$KEY" -p "$PORT" \
    -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    -o BatchMode=yes -o ConnectTimeout=10 -o IdentitiesOnly=yes \
    root@127.0.0.1 'echo "  >>> root 登录成功: $(id)"' 2>&1 | grep -v "Warning: Permanently added" | tail -4
RC2=${PIPESTATUS[0]}
echo "  ssh 退出码 = $RC2"

echo "=== 5. 清理 ==="
pkill -f "dropbear.*-p $PORT" 2>/dev/null
umount "$MNT/proc" 2>/dev/null; umount "$MNT/sys" 2>/dev/null
umount "$MNT/dev" 2>/dev/null;  umount "$MNT" 2>/dev/null
echo "  已清理"

if [ "$RC1" = "0" ]; then
    echo "=== 结论：密钥登录可用（charleschan）==="
else
    echo "=== 结论：charleschan 登录失败，需排查 ==="
fi
