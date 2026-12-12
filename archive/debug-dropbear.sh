#!/bin/bash
# 调试：为什么 dropbear 起不来
MNT=/mnt/lmi-rtest
IMG=/tmp/lmi-rtest.img

echo "=== 挂载状态 ==="
mount | grep lmi-rtest
echo "=== 是否已有 dropbear 进程 ==="
ps -ef | grep -c dropbear
ps -ef | grep dropbear | grep -v grep | head -5

echo "=== 补齐伪文件系统 ==="
for d in dev proc sys; do
    if ! mountpoint -q "$MNT/$d"; then
        mount --bind "/$d" "$MNT/$d" && echo "  bind $d OK" || echo "  bind $d 失败"
    else
        echo "  $d 已挂载"
    fi
done
mkdir -p "$MNT/dev/pts" "$MNT/run"

echo "=== 直接前台跑 dropbear（-F 不后台）看报错 ==="
pkill -x dropbear 2>/dev/null
timeout 5 chroot "$MNT" /usr/sbin/dropbear -F -R -p 2222 -E 2>&1 | head -20
echo "  (上面是 5 秒内的输出)"

echo "=== 后台跑一次并检查端口 ==="
chroot "$MNT" /usr/sbin/dropbear -R -p 2222 -P /run/db2.pid
sleep 2
echo "--- ss -ltnp ---"
ss -ltnp 2>/dev/null | grep -E ':2222|:22 ' || echo "  没有 2222 监听"
echo "--- ps ---"
ps -ef | grep dropbear | grep -v grep | head -5
echo "--- pid 文件 ---"
cat "$MNT/run/db2.pid" 2>/dev/null; echo

echo "=== 尝试连接 ==="
cp /mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45/.ssh/lmi_key /tmp/lmi_test_key
chmod 600 /tmp/lmi_test_key
ssh -i /tmp/lmi_test_key -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    -o BatchMode=yes -o ConnectTimeout=8 -o IdentitiesOnly=yes \
    charleschan@127.0.0.1 'echo LOGIN_OK; id' 2>&1 | tail -8
echo "  ssh rc = $?"
