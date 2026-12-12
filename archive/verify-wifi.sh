#!/bin/bash
# verify-wifi.sh — 重启设备并在干净状态下跑 WiFi 起链验证
set -u
SSHOPT="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -i .ssh/lmi_key"
T=charleschan@172.16.42.1

say() { echo "[$(date '+%H:%M:%S')] $*"; }

OLD=$(timeout 12 ssh $SSHOPT -o ConnectTimeout=5 $T 'cat /proc/sys/kernel/random/boot_id' 2>/dev/null)
say "重启前 boot_id=$OLD"

say "发出重启"
timeout 15 ssh $SSHOPT -o ConnectTimeout=5 $T 'sudo -n sync; sudo -n sh -c "echo b > /proc/sysrq-trigger"' 2>&1 | tail -1

say "等待重新上线"
UP=0
for i in $(seq 1 40); do
  sleep 2
  if timeout 5 ssh $SSHOPT -o ConnectTimeout=3 $T 'true' 2>/dev/null; then
    say "已上线（约 $((i*2)) 秒）"
    UP=1
    break
  fi
done
if [ "$UP" = 0 ]; then say "!!! 80 秒内未上线"; exit 1; fi

NEW=$(timeout 10 ssh $SSHOPT -o ConnectTimeout=5 $T 'cat /proc/sys/kernel/random/boot_id' 2>/dev/null)
say "新 boot_id=$NEW"
[ "$OLD" != "$NEW" ] && say "确认是新一次启动" || say "!!! boot_id 未变，重启可能没生效"

say "等待开机脚本跑完（最多 120 秒）"
DONE=0
for i in $(seq 1 30); do
  R=$(timeout 6 ssh $SSHOPT -o ConnectTimeout=3 $T 'grep -c "rootfs setup done" /lmi-boot.log 2>/dev/null' 2>/dev/null)
  if [ "${R:-0}" = "1" ]; then
    say "开机脚本已完成（约 $((i*4)) 秒）"
    DONE=1
    break
  fi
  sleep 4
done
[ "$DONE" = 0 ] && say "开机脚本日志未确认，继续执行（不阻塞）"

say "=== 执行 WiFi 起链验证 ==="
timeout 120 ssh $SSHOPT -o ConnectTimeout=8 $T 'sudo -n sh /usr/local/bin/lmi-wifi-try' 2>&1 | tail -60

say "=== 收尾：再查一次接口与状态 ==="
timeout 20 ssh $SSHOPT -o ConnectTimeout=6 $T 'ls /sys/class/net | tr "\n" " "; echo; for m in /sys/bus/mhi/devices/*/; do [ -d "$m" ] && echo "MHI $(basename $m) state=$(cat $m/state 2>/dev/null)"; done' 2>&1 | tail -6
say "完成"
