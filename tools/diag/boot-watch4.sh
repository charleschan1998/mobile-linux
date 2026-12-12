#!/bin/bash
# 断电→上电监视：等设备重新枚举、SSH 就绪，然后验证新内核与容器能力。
# 必须有「先 down 再 up」的门禁，否则会把当前在线会话误判为成功。
set -uo pipefail
cd "$(dirname "$0")"

IP=172.16.42.1
KEY=.ssh/lmi_key
LIMIT=${WATCH_LIMIT:-420}
SSHOPT="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=8 -o BatchMode=yes"

ping_ok() { ping -n 1 -w 500 "$IP" >/dev/null 2>&1; }
port_open() {
  python -c "
import socket,sys
s=socket.socket(); s.settimeout(1.5)
try: s.connect(('$IP',$1)); print('OPEN')
except Exception: print('closed')
finally: s.close()" 2>/dev/null
}

echo "[watch] 开始监视（${LIMIT}s 窗口），等待断电 ↓"
t0=$(date +%s)
saw_down=0
while :; do
  now=$(date +%s); el=$((now-t0))
  [ $el -ge $LIMIT ] && { echo "[watch] 超时未观测到重启，退出"; exit 1; }
  p=$(ping_ok && echo up || echo down)
  if [ "$p" = "down" ]; then
    saw_down=1
    echo "[watch] t+${el}s  ping=down  ← 已观测断电"
    break
  fi
  sleep 2
done

echo "[watch] 等待重新上电..."
while :; do
  now=$(date +%s); el=$((now-t0))
  [ $el -ge $LIMIT ] && { echo "[watch] 超时：上电后一直没网络（可能内核没起来）"; exit 2; }
  if ping_ok; then
    s=$(port_open 22)
    echo "[watch] t+${el}s  ping=up  ssh22=$s"
    [ "$s" = "OPEN" ] && break
  fi
  sleep 2
done

echo "[watch] ★★★ SSH 就绪，开始验证新内核"
sleep 2
ssh $SSHOPT -i "$KEY" charleschan@"$IP" 'sh -s' <<'REMOTE' 2>&1 | sed 's/^/    /'
echo "== 内核 =="
uname -r
echo "== 启动 =="
cat /proc/uptime
echo "== 命名空间 =="
ls /proc/self/ns/ | tr '\n' ' '; echo
echo "== PID 命名空间实测 =="
if sudo -n unshare --fork --pid --mount-proc echo PID_NS_OK 2>&1 | tail -1; then :; fi
echo "== cgroup 挂载 =="
mount | grep cgroup | awk '{print $3}' | tr '\n' ' '; echo
echo "== 服务 =="
ps | grep -c '[d]ropbear'
echo "== 磁盘/路由 =="
df -h / | tail -1
ip route | grep default
REMOTE
echo "[watch] 验证结束"
