#!/bin/bash
# 冷启动验证：确认 ①新一次启动 ②时间自动校准 ③cgroup ④dockerd 自启 ⑤容器可跑
set -uo pipefail
cd "$(dirname "$0")"

IP=172.16.42.1
KEY=.ssh/lmi_key
BASE="${BASE:?需要 BASE=旧boot_id}"
SSHOPT="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5 -o BatchMode=yes -o LogLevel=ERROR"

say() { echo "[cold] $(date +%H:%M:%S) $*"; }

say "等待新一次启动（基线 $BASE）"
bid=""
for i in $(seq 1 150); do
  bid=$(ssh $SSHOPT -i "$KEY" charleschan@"$IP" 'cat /proc/sys/kernel/random/boot_id' 2>/dev/null)
  if [ -n "$bid" ] && [ "$bid" != "$BASE" ]; then
    say "★ 新启动 boot_id=$bid"
    break
  fi
  sleep 2
done
[ -n "$bid" ] && [ "$bid" != "$BASE" ] || { say "超时：没等到重启"; exit 9; }

# 等 /lmi-setup.sh 真正跑完（校时在末尾且带重试，最坏约 80s）
say "等待开机脚本执行完（轮询 rootfs setup done，上限 150s）"
_done=0
for i in $(seq 1 50); do
  if ssh $SSHOPT -i "$KEY" charleschan@"$IP" 'grep -q "rootfs setup done" /lmi-boot.log' 2>/dev/null; then
    say "开机脚本已完成（等待 $((i*3))s）"
    _done=1
    break
  fi
  sleep 3
done
[ $_done -eq 1 ] || say "开机脚本 150s 内未出现 done，仍继续采集"
sleep 3

say "开始采集"
ssh $SSHOPT -i "$KEY" charleschan@"$IP" 'sh -s' <<'REMOTE' 2>&1 | sed 's/^/    /'
echo "====== 内核 ======"
uname -v
echo "====== 时间（校时是否生效）======"
date -u
echo "====== 命名空间 ======"
ls /proc/self/ns/ | tr '\n' ' '; echo
echo "====== cgroup ======"
mount | grep cgroup | awk '{print $3}' | tr '\n' ' '; echo
echo "====== 开机日志关键行 ======"
grep -E "校时|dockerd|cgroup v1|rootfs setup|safe mode 就绪" /lmi-boot.log 2>/dev/null | tail -8
echo "====== dockerd 是否自启 ======"
ps | grep -c '[d]ockerd'
sudo -n docker version --format 'Server={{.Server.Version}}' 2>&1 | tail -1
echo "====== 容器实测 ======"
sudo -n docker run --rm busybox sh -c 'echo COLD_BOOT_CONTAINER_OK; echo hostname=$(hostname)' 2>&1 | tail -3
echo "====== 网络/电量 ======"
ip route | grep default
echo "capacity=$(cat /sys/class/power_supply/battery/capacity)% status=$(cat /sys/class/power_supply/battery/status)"
REMOTE
say "冷启动验证结束"
