#!/bin/bash
# 端到端：起 dropbear -> 从 WSL 侧用密钥登录 -> 收尾
# 不用 pkill，只用 pid 文件，避免误伤
MNT=/mnt/lmi-rtest
IMG=/tmp/lmi-rtest.img
KEY=/tmp/lmi_test_key
PORT=2222
LOG=/tmp/ssh-test.log
exec > "$LOG" 2>&1

echo "=== 0. 挂载 ==="
mkdir -p "$MNT"
if ! mountpoint -q "$MNT"; then
    mount -o loop,rw "$IMG" "$MNT" || { echo "挂载失败"; exit 1; }
fi
for d in dev proc sys; do
    mountpoint -q "$MNT/$d" || mount --bind "/$d" "$MNT/$d"
done
mkdir -p "$MNT/dev/pts" "$MNT/run"
echo "  挂载就绪"

echo "=== 1. 前置状态 ==="
stat -c '  %a %u:%g %n' "$MNT/home/charleschan" "$MNT/home/charleschan/.ssh" \
      "$MNT/home/charleschan/.ssh/authorized_keys" 2>&1
echo -n "  shell: "; awk -F: '$1=="charleschan"{print $7}' "$MNT/etc/passwd"
echo -n "  ash 存在: "; ls "$MNT/usr/bin/ash" >/dev/null 2>&1 && echo 是 || echo 否

echo "=== 2. 起 dropbear :$PORT ==="
rm -f "$MNT/run/db.pid"
chroot "$MNT" /usr/sbin/dropbear -R -p "$PORT" -P /run/db.pid
echo "  dropbear 退出码 = $?"
sleep 2
PID=$(cat "$MNT/run/db.pid" 2>/dev/null)
echo "  pid = ${PID:-无}"
ss -ltn 2>/dev/null | grep ":$PORT" || echo "  端口未监听"

echo "=== 3. 用密钥登录 charleschan ==="
cp /mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45/.ssh/lmi_key "$KEY"
chmod 600 "$KEY"
ssh -i "$KEY" -p "$PORT" \
    -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    -o BatchMode=yes -o ConnectTimeout=10 -o IdentitiesOnly=yes \
    -o LogLevel=ERROR \
    charleschan@127.0.0.1 'echo "LOGIN_OK"; id; echo "shell=$0"; cat /etc/hostname 2>/dev/null'
echo "  ssh 退出码 = $?"

echo "=== 4. 收尾 ==="
if [ -n "${PID:-}" ]; then kill "$PID" 2>/dev/null; echo "  已结束 dropbear $PID"; fi
umount "$MNT/proc" 2>/dev/null
umount "$MNT/sys"  2>/dev/null
umount "$MNT/dev"  2>/dev/null
umount "$MNT"      2>/dev/null
echo "  已卸载"
echo "=== done ==="
