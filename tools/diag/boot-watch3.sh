#!/bin/bash
# 冷启动监视 v3：等断电 -> 等重新上电 -> 确认 SSH 自动就绪
# 只读，不做任何写入。任何一次探测失败都不会让脚本崩溃。
cd "$(dirname "$0")" || exit 1

LIMIT=${WATCH_LIMIT:-420}
START=$(date +%s)
SSH_KEY=".ssh/lmi_key"

probe() {
  python - "$1" <<'PY' 2>/dev/null
import socket,sys
port=int(sys.argv[1])
s=socket.socket(); s.settimeout(1.5)
try:
    s.connect(('172.16.42.1',port))
    if port==22:
        s.settimeout(2.0)
        b=s.recv(64)
        print('OPEN' if b.startswith(b'SSH-') else 'OPEN_NOSSH')
    else:
        print('OPEN')
except Exception:
    print('closed')
finally:
    s.close()
PY
}

ping1() { ping -n 1 -w 500 172.16.42.1 >/dev/null 2>&1 && echo up || echo down; }

echo "$(date +%H:%M:%S)  ===== 冷启动监视 v3（最长 ${LIMIT}s）====="
echo "$(date +%H:%M:%S)  等待：断电(down) -> 重新上电 -> ssh 22 自动 OPEN"
echo "$(date +%H:%M:%S)  现在请：长按电源 15s -> 松手 3s -> 短按电源"

down_seen=0
boot_seen=0
last=""
while :; do
  now=$(date +%s); el=$((now-START))
  [ $el -ge $LIMIT ] && { echo "$(date +%H:%M:%S)  窗口结束，未观测到完整冷启动"; break; }

  p=$(ping1)
  t=$(probe 23)
  s=$(probe 22)
  line="ping=$p telnet=$t ssh=$s"

  if [ "$p" = "down" ]; then
    if [ $down_seen -eq 0 ]; then echo "$(date +%H:%M:%S)  t+${el}s  ↓ 已断电 $line"; down_seen=1; fi
  else
    if [ $down_seen -eq 1 ] && [ $boot_seen -eq 0 ]; then
      echo "$(date +%H:%M:%S)  t+${el}s  ↑ 重新上电 $line"
      boot_seen=1
    fi
    if [ "$s" = "OPEN" ] && [ $boot_seen -eq 1 ]; then
      echo "$(date +%H:%M:%S)  t+${el}s  ★★★ SSH 自动就绪 $line"
      echo "--- 验证登录 ---"
      ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=8 \
          -o BatchMode=yes -i "$SSH_KEY" charleschan@172.16.42.1 \
          "cat /proc/uptime; uname -r; id -un" 2>&1 | tail -6
      echo "=== 冷启动验证成功 ==="
      exit 0
    fi
  fi

  # 心跳：每 20 秒或状态变化时打一行
  if [ "$line" != "$last" ] || [ $((el % 20)) -lt 4 ]; then
    echo "$(date +%H:%M:%S)  t+${el}s  $line"
    last="$line"
  fi
  sleep 4
done
echo "$(date +%H:%M:%S)  ===== 监视结束 ====="
