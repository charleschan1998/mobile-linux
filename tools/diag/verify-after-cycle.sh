#!/bin/bash
# 不依赖"先看到断电"的验证器：用 boot_id 判断是否发生了新的一次启动。
# 用法：BASE=<旧boot_id> WATCH=3600 bash verify-after-cycle.sh
set -uo pipefail
cd "$(dirname "$0")"

IP=172.16.42.1
KEY=.ssh/lmi_key
BASE="${BASE:?需要传入旧 boot_id}"
LIMIT="${WATCH:-3600}"
SSHOPT="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=6 -o BatchMode=yes -o LogLevel=ERROR"

say() { echo "[verify] $(date +%H:%M:%S) $*"; }

say "基线 boot_id=$BASE  窗口 ${LIMIT}s"
t0=$(date +%s)
phase=0
while :; do
  el=$(( $(date +%s) - t0 ))
  [ $el -ge $LIMIT ] && { say "超时：${LIMIT}s 内没有观测到新的一次启动"; exit 9; }

  bid=$(ssh $SSHOPT -i "$KEY" charleschan@"$IP" 'cat /proc/sys/kernel/random/boot_id' 2>/dev/null)
  if [ -n "$bid" ] && [ "$bid" != "$BASE" ]; then
    say "★ 检测到新启动 (boot_id=$bid, 用时 ${el}s)"
    phase=1
    break
  fi
  [ $((el % 60)) -lt 2 ] && say "t+${el}s 等待中（设备可能处于关机/充电状态）"
  sleep 2
done

[ $phase -eq 1 ] || exit 1

# 给 init 脚本留出跑完的时间
sleep 25
say "开始采集内核与容器能力"

ssh $SSHOPT -i "$KEY" charleschan@"$IP" 'sh -s' <<'REMOTE' 2>&1 | sed 's/^/    /'
echo "====== 内核 ======"
uname -r; uname -v
echo "====== 启动时长 ======"
cat /proc/uptime | awk '{printf "%.0f 秒\n", $1}'
echo "====== 命名空间 ======"
ls /proc/self/ns/ | tr '\n' ' '; echo
echo "====== PID 命名空间实测 ======"
if sudo -n unshare --fork --pid --mount-proc echo PID_NS_OK 2>&1 | tail -1; then :; fi
echo "====== cgroup ======"
mount | grep cgroup | awk '{print $3}' | tr '\n' ' '; echo
echo "------ cgroup 控制器 ------"
cat /proc/cgroups 2>/dev/null | awk 'NR==1 || $4==1'
echo "====== 服务 ======"
echo "dropbear 进程数: $(ps | grep -c '[d]ropbear')"
echo "====== 磁盘/网络 ======"
df -h / | tail -1
ip route | grep default
echo "------ 出网实测 ------"
sudo -n ping -c 1 -W 3 223.5.5.5 2>&1 | tail -2
sudo -n wget -q -T 6 -O /dev/null http://223.5.5.5 2>&1 && echo "HTTP 可达"
echo "====== 时间 ======"
date -u
echo "====== 电池 ======"
echo "capacity=$(cat /sys/class/power_supply/battery/capacity 2>/dev/null)% status=$(cat /sys/class/power_supply/battery/status 2>/dev/null) volt=$(cat /sys/class/power_supply/battery/voltage_now 2>/dev/null)"
REMOTE

say "验证结束"
