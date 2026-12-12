#!/bin/bash
# ============================================================================
# insp-run.sh —— 只读全量诊断（不写任何分区）
#
#   1) 等 fastboot（最长 1800s，随时按键都能接住）
#   2) product / 链路门禁
#   3) fastboot boot images/boot-diag.img （纯内存引导）
#   4) 等 telnet 23
#   5) 跑 insp-dump.py 取全部只读证据
#
# 用法：bash insp-run.sh
# ============================================================================
set -u
set -o pipefail

ROOT="/c/Users/85254/WorkBuddy/2026-12-09-20-01-45"
FB="$ROOT/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
IMG="$ROOT/images/boot-diag.img"
LOG="$ROOT/insp-run.log"
TMP="$ROOT/.insp.tmp"

: > "$LOG"
say(){ echo "$(date +%H:%M:%S)  $*" | tee -a "$LOG" >&2; }
die(){ say "!!! 中止：$*"; rm -f "$TMP"; exit 1; }

port_open(){
  python3 -c "
import socket,sys
try:
    s=socket.create_connection(('172.16.42.1',23),timeout=1.5); s.close(); sys.exit(0)
except Exception: sys.exit(1)" 2>/dev/null
}

[ -f "$IMG" ] || die "找不到 $IMG"
say "镜像 $(basename "$IMG")  $(stat -c %s "$IMG") 字节  md5=$(md5sum "$IMG" | awk '{print $1}')"

say "===== 等待 fastboot 设备（最长 1800s）====="
FOUND=0
for i in $(seq 1 1800); do
  if "$FB" devices 2>/dev/null | tr -d '\r' | grep -q "fastboot"; then
    say "    发现: $("$FB" devices 2>/dev/null | tr -d '\r' | awk 'NF{print $1; exit}')  (t+${i}s)"
    FOUND=1; break
  fi
  [ $((i % 30)) -eq 0 ] && say "    t+${i}s 仍在等待…"
  sleep 1
done
[ "$FOUND" -eq 1 ] || die "等待 1800s 仍无 fastboot 设备"

say "===== product 核对 ====="
P=$(timeout 15 "$FB" getvar product 2>&1 | tr -d '\r' | grep -oE 'product: *[A-Za-z0-9_]+' | head -1 | sed 's/.*: *//')
say "    product = ${P:-（读不到）}"
[ "${P:-}" = "lmi" ] || die "product 不是 lmi，停止"

say "===== 链路健康（5 次只读 getvar）====="
OK=0
for i in 1 2 3 4 5; do
  T0=$(date +%s%N)
  OUT=$(timeout 15 "$FB" getvar product 2>&1 | tr -d '\r')
  T1=$(date +%s%N); DT=$(( (T1-T0)/1000000 ))
  if printf '%s' "$OUT" | grep -q "product: *lmi" && [ "$DT" -le 4000 ]; then
    OK=$((OK+1)); say "    第${i}次 OK ${DT}ms ($OK/5)"
  else
    say "    第${i}次 失败/慢 ${DT}ms"
  fi
  sleep 1
done
[ "$OK" -eq 5 ] || die "链路不健康（$OK/5），拒绝引导"

say "===== 内存引导 diag 镜像（不写分区）====="
: > "$TMP"
timeout 400 "$FB" boot "$IMG" > "$TMP" 2>&1
sed 's/\r$//' "$TMP" | sed 's/^/    | /' | tee -a "$LOG"
grep -qiE 'FAILED|no link|Invalid' "$TMP" && die "fastboot boot 失败"
say "    -> 引导已下发"

say "===== 等 telnet 23（最长 180s）====="
UP=0
for i in $(seq 1 180); do
  if port_open; then say "    t+${i}s telnet 就绪"; UP=1; break; fi
  [ $((i % 20)) -eq 0 ] && say "    t+${i}s 还没起来…"
  sleep 1
done
[ "$UP" -eq 1 ] || die "telnet 没起来"

say "===== 全量只读诊断 ====="
( cd "$ROOT" && python3 insp-dump.py ) 2>&1 | tee -a "$LOG"

rm -f "$TMP"
say "########## 完成 ##########"
