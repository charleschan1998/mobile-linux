#!/bin/bash
# 冷启动 + 出网 一体化验证：等断电 -> 上电 -> SSH 起来 -> 自动跑一整套检查
# 只读验证，不改任何东西。
cd "$(dirname "$0")" || exit 1

LIMIT=${WATCH_LIMIT:-420}
KEY=".ssh/lmi_key"
SSHOPT="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=8 -o BatchMode=yes"

probe22() {
  python - <<'PY' 2>/dev/null
import socket
s=socket.socket(); s.settimeout(1.5)
try:
    s.connect(('172.16.42.1',22))
    s.settimeout(2.0)
    print('OPEN' if s.recv(64).startswith(b'SSH-') else 'OPEN_NOSSH')
except Exception:
    print('closed')
finally:
    s.close()
PY
}

ping1() { ping -n 1 -w 500 172.16.42.1 >/dev/null 2>&1 && echo up || echo down; }

echo "$(date +%H:%M:%S)  ===== 冷启动 + 出网 验证（最长 ${LIMIT}s）====="
echo "$(date +%H:%M:%S)  请：长按电源 15s -> 松手 3s -> 短按电源"

START=$(date +%s); down=0; up=0
while :; do
  el=$(( $(date +%s) - START ))
  [ $el -ge $LIMIT ] && { echo "$(date +%H:%M:%S)  窗口结束"; break; }
  p=$(ping1); s=$(probe22)

  if [ "$p" = "down" ] && [ $down -eq 0 ]; then
    echo "$(date +%H:%M:%S)  ↓ 已断电"; down=1
  fi
  if [ $down -eq 1 ] && [ $up -eq 0 ] && [ "$s" = "OPEN" ]; then
    echo "$(date +%H:%M:%S)  ↑ SSH 已自动就绪，开始验证"
    up=1
    ssh $SSHOPT -i "$KEY" charleschan@172.16.42.1 'sh -s' <<'REMOTE' 2>&1 | sed 's/^/    /'
echo "== 启动 =="
cat /proc/uptime
echo "== 磁盘 =="
df -h / | tail -1
echo "== 路由 =="
ip route | head -3
echo "== DNS =="
head -2 /etc/resolv.conf
echo "== 出网 ping =="
sudo -n ping -c 2 -W 3 223.5.5.5 2>&1 | tail -2
echo "== 出网 DNS =="
nslookup mirrors.aliyun.com 2>&1 | grep -A1 "Name:" | head -2
echo "== 无代理 apk =="
sudo -n env -u http_proxy -u https_proxy apk update 2>&1 | tail -1
echo "== SSH/服务 =="
ps | grep -c '[d]ropbear'
REMOTE
    echo "$(date +%H:%M:%S)  ===== 验证完成 ====="
    exit 0
  fi
  sleep 4
done
echo "$(date +%H:%M:%S)  ===== 结束 ====="
