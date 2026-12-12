#!/bin/bash
# ============================================================================
# diag-run.sh —— 只读诊断：进 fastboot -> 查参数 -> 内存引导 diag 镜像
#
#   bash diag-run.sh
#
# 这个脚本**不写任何分区**：只做 getvar（只读）+ `fastboot boot`（纯内存引导）。
# 目的是回答三个问题：
#   1) 设备现在到底什么状态（电量、解锁、slot、分区）
#   2) boot 分区里是不是真的躺着 boot-safe.img
#   3) 上一次引导为什么死（ramoops / last_kmsg）
# ============================================================================
set -u
set -o pipefail

ROOT="/c/Users/85254/WorkBuddy/2026-12-09-20-01-45"
FB="$ROOT/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
IMG="$ROOT/images/boot-diag.img"
LOG="$ROOT/diag-run.log"
TMP="$ROOT/.diag.tmp"

: > "$LOG"
say(){ echo "$(date +%H:%M:%S)  $*" | tee -a "$LOG" >&2; }
die(){ say "!!! 中止：$*"; rm -f "$TMP"; exit 1; }

fb_run(){
  local tmo="$1" desc="$2"; shift 2
  say "--- $desc  (fastboot $*)"
  : > "$TMP"
  timeout "$tmo" "$FB" "$@" > "$TMP" 2>&1
  local rc=$?
  sed 's/\r$//' "$TMP" | sed 's/^/    | /' | tee -a "$LOG"
  local out; out=$(sed 's/\r$//' "$TMP")
  [ -z "$out" ] && die "$desc：输出为空（rc=$rc）"
  if printf '%s' "$out" | grep -qiE 'FAILED|no link|Invalid|not found'; then
    die "$desc：$(printf '%s' "$out" | head -2 | tr '\n' ' ')"
  fi
  printf '%s' "$out" | grep -q "Finished. Total time" || die "$desc：缺少 Finished 标记（rc=$rc）"
  say "    -> 成功"
}

wait_fastboot(){
  local limit="${1:-600}" i
  say "===== 等待 fastboot 设备（最长 ${limit}s）====="
  for i in $(seq 1 "$limit"); do
    if "$FB" devices 2>/dev/null | tr -d '\r' | grep -q "fastboot"; then
      say "    发现: $("$FB" devices 2>/dev/null | tr -d '\r' | awk 'NF{print $1; exit}')  (t+${i}s)"
      return 0
    fi
    [ $((i % 30)) -eq 0 ] && say "    t+${i}s 仍在等待…"
    sleep 1
  done
  die "等待 ${limit}s 仍无 fastboot 设备"
}

sn_gate(){
  local i sn
  say "===== 序列号门禁 ====="
  for i in 1 2 3; do
    sn=$("$FB" devices 2>/dev/null | tr -d '\r' | awk 'NF{print $1; exit}')
    say "    第${i}次 = ${sn:-（空）}"
    case "${sn:-}" in
      ""|"????????????") sleep 3 ;;
      *) return 0 ;;
    esac
  done
  die "序列号读不到（$sn），USB 链路已损坏"
}

link_health(){
  local i t0 t1 dt out ok=0 bad=0
  say "===== 链路健康（只读，5 次 getvar）====="
  for i in 1 2 3 4 5; do
    t0=$(date +%s%N)
    out=$(timeout 15 "$FB" getvar product 2>&1 | tr -d '\r')
    t1=$(date +%s%N); dt=$(( (t1 - t0) / 1000000 ))
    if printf '%s' "$out" | grep -q "product: *lmi" && ! printf '%s' "$out" | grep -qiE 'FAILED|121'; then
      if [ "$dt" -le 4000 ]; then ok=$((ok+1)); say "    getvar 第${i}次 OK  ${dt}ms  ($ok/5)"
      else bad=$((bad+1)); say "    getvar 第${i}次 太慢 ${dt}ms"; fi
    else
      bad=$((bad+1)); say "    getvar 第${i}次 失败 ${dt}ms"
    fi
    sleep 1
  done
  [ "$ok" -eq 5 ] && [ "$bad" -eq 0 ] || die "链路不健康（$ok/5），拒绝引导"
  say "    -> 链路健康"
}

port_open(){
  python3 -c "
import socket,sys
try:
    s=socket.create_connection(('172.16.42.1',$1),timeout=1.5); s.close(); sys.exit(0)
except Exception: sys.exit(1)" 2>/dev/null
}

say "########## diag-run.sh（只读诊断，不写任何分区）##########"

[ -f "$IMG" ] || die "找不到 $IMG"
say "镜像 $(basename "$IMG")  $(stat -c %s "$IMG") 字节  md5=$(md5sum "$IMG" | awk '{print $1}')"

wait_fastboot 600
sn_gate

say "===== 设备参数（全部只读）====="
P=$(timeout 15 "$FB" getvar product 2>&1 | tr -d '\r' | grep -oE 'product: *[A-Za-z0-9_]+' | head -1 | sed 's/.*: *//')
say "    product       = ${P:-（读不到）}"
[ "${P:-}" = "lmi" ] || die "product 不是 lmi（读到 ${P:-空}），停止"

for kv in battery-voltage battery-soc-off unlocked secure current-slot slot-count \
          partition-size:boot partition-type:boot partition-size:dtbo \
          partition-size:vbmeta partition-type:vbmeta; do
  V=$(timeout 15 "$FB" getvar "$kv" 2>&1 | tr -d '\r' | head -2 | tr '\n' ' ')
  say "    $kv = ${V:-（读不到）}"
done

say "===== 完整 getvar all -> diag-getvar.log ====="
timeout 40 "$FB" getvar all > "$ROOT/diag-getvar.log" 2>&1
say "    已存 $(wc -l < "$ROOT/diag-getvar.log") 行"

link_health

say "===== 内存引导 diag 镜像（不写分区）====="
fb_run 400 "boot diag" boot "$IMG"

say "===== 等 USB 网卡（最长 120s）====="
for i in $(seq 1 120); do
  if [ $((i % 3)) -eq 1 ]; then
    N=$(powershell -NoProfile -Command "(Get-PnpDevice -PresentOnly | Where-Object { \$_.InstanceId -match 'VID_0525' } | Measure-Object).Count" 2>/dev/null | tr -d '\r\n ')
    if [ -n "${N:-}" ] && [ "${N:-0}" != "0" ]; then
      say "    t+${i}s  RNDIS 已枚举（$N 个）"
      break
    fi
  fi
  [ $((i % 15)) -eq 0 ] && say "    t+${i}s  还没看到 RNDIS…"
  sleep 1
done

say "===== 等 DHCP / 地址（最长 60s）====="
for i in $(seq 1 60); do
  if ipconfig 2>/dev/null | grep -q "172\.16\.42\."; then
    say "    t+${i}s  本机已拿到 172.16.42.x"
    ipconfig 2>/dev/null | grep -A6 -i "以太网\|Ethernet" | grep -B1 -A4 "172\.16\.42" | sed 's/^/    /' | tee -a "$LOG"
    break
  fi
  [ $((i % 15)) -eq 0 ] && say "    t+${i}s  还没有 172.16.42.x"
  sleep 1
done

say "===== 等 telnet 23（最长 60s）====="
OK=0
for i in $(seq 1 60); do
  if port_open 23; then say "    t+${i}s  telnet 就绪"; OK=1; break; fi
  sleep 1
done

if [ "$OK" -eq 0 ]; then
  say "!!! telnet 没起来"
  say "!!! 本机地址："
  ipconfig 2>/dev/null | grep -B4 "172\.16\.42" | sed 's/^/    /' | tee -a "$LOG"
  die "无法连接 172.16.42.1:23"
fi

say "===== 采集证据 ====="
python3 "$ROOT/diag-inspect.py" 2>&1 | tee -a "$LOG"

rm -f "$TMP"
say "########## 完成 ##########"
