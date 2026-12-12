#!/usr/bin/env bash
# 冷启动监视：等设备断电重启后，看 telnet 是否自己起来（验证 BCB 修复）
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FB="$ROOT/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
LOG="$ROOT/boot-watch.log"
LIMIT="${WATCH_LIMIT:-300}"

say() { echo "$(date +%H:%M:%S)  $*" | tee -a "$LOG" >&2; }
: > "$LOG"
say "===== 冷启动监视开始（最长 ${LIMIT}s）====="
say "判定：telnet 23 通 → BCB 修复成功，分区引导打通"

DOWN_SEEN=0
for i in $(seq 1 "$LIMIT"); do
    P="down"; ping -n 1 -w 400 172.16.42.1 >/dev/null 2>&1 && P="up"
    if [ "$P" = "down" ]; then DOWN_SEEN=1; fi
    T=$(python -c "
import socket
s=socket.socket(); s.settimeout(1.0)
try: s.connect(('172.16.42.1',23)); print('open')
except Exception: print('closed')
finally: s.close()" 2>/dev/null)
    if [ "$T" = "open" ] && [ "$DOWN_SEEN" = "1" ]; then
        say "t+${i}s  ★★★ telnet 恢复（断电后重新起来）"
        sleep 4
        python "$ROOT/lmi_raw.py" "cat /proc/uptime" 2>&1 | tee -a "$LOG" | tail -8
        python "$ROOT/lmi_raw.py" "cat /proc/cmdline | tr ' ' '\n' | grep dtbo_idx" 2>&1 | tee -a "$LOG" | tail -6
        exit 0
    fi
    if timeout 6 "$FB" devices 2>/dev/null | tr -d '\r' | grep -q fastboot; then
        say "t+${i}s  设备出现在 fastboot（说明又进了引导菜单，不是正常引导）"
        exit 3
    fi
    [ $((i % 15)) -eq 0 ] && say "t+${i}s  ping=$P telnet=$T  断电已观测=${DOWN_SEEN}"
    sleep 1
done
say "===== ${LIMIT}s 内 telnet 未恢复 ====="
say "  断电观测=${DOWN_SEEN}（0 表示一直没检测到断电）"
