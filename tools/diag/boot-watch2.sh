#!/usr/bin/env bash
# 冷启动监视 v2：断电 → 上电 → 分别探测 telnet 23（生命线）与 ssh 22（目标）
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FB="$ROOT/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
LOG="$ROOT/boot-watch2.log"
LIMIT="${WATCH_LIMIT:-300}"

say() { echo "$(date +%H:%M:%S)  $*" | tee -a "$LOG" >&2; }
port() { python -c "
import socket,sys
s=socket.socket(); s.settimeout(1.0)
try: s.connect(('172.16.42.1',$1)); print('open')
except Exception: print('closed')
finally: s.close()" 2>/dev/null; }
banner() { python -c "
import socket
s=socket.socket(); s.settimeout(4)
try:
    s.connect(('172.16.42.1',22)); print(s.recv(128).decode('utf-8','replace').strip())
except Exception as e: print('(no banner: %s)' % e)
finally: s.close()" 2>/dev/null; }

: > "$LOG"
say "===== 冷启动监视 v2（最长 ${LIMIT}s）====="
say "telnet 23 = 生命线 / ssh 22 = 目标"

DOWN=0; TEL=0; SSH=0
for i in $(seq 1 "$LIMIT"); do
    P="down"; ping -n 1 -w 300 172.16.42.1 >/dev/null 2>&1 && P="up"
    [ "$P" = "down" ] && DOWN=1
    T=$(port 23); S=$(port 22)
    [ "$T" = "open" ] && TEL=1
    [ "$S" = "open" ] && SSH=1
    if [ "$DOWN" = "1" ] && { [ "$TEL" = "1" ] || [ "$SSH" = "1" ]; }; then
        say "t+${i}s  ★ 断电后重新起来  telnet23=$T  ssh22=$S"
        if [ "$S" = "open" ]; then
            say "  ssh banner: $(banner)"
            say "  ★★★ SSH 已就绪：ssh charleschan@172.16.42.1"
        else
            say "  telnet 有、SSH 没有 —— 从 telnet 进去查 dropbear"
        fi
        sleep 2
        python "$ROOT/lmi_raw.py" "cat /proc/uptime" 20 2>&1 | tee -a "$LOG" | tail -6
        exit 0
    fi
    if timeout 6 "$FB" devices 2>/dev/null | tr -d '\r' | grep -q fastboot; then
        say "t+${i}s  设备停在 fastboot（未正常引导）"; exit 3
    fi
    [ $((i % 15)) -eq 0 ] && say "t+${i}s  ping=$P telnet=$T ssh=$S  断电已观测=$DOWN"
    sleep 1
done
say "===== ${LIMIT}s 内未起来 ====="
say "  断电观测=$DOWN  telnet见过=$TEL  ssh见过=$SSH"
