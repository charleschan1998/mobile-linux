#!/bin/bash
# ============================================================================
# probe-run.sh —— 刷入探针镜像并重启（只写 boot 分区）
#
#   bash probe-run.sh
#
# 探针 init 的第一件事就是往 boot 分区 100MiB 处写 "P1-kernel-alive"。
# 重启后如果没有 USB：
#   - 黑匣子有 P1  -> 内核跑了，问题在 gadget 之后
#   - 黑匣子全零    -> 内核没跑，问题在 ABL（AVB / dtbo）
# 读黑匣子：bash bb-read.sh
# ============================================================================
set -u
set -o pipefail

ROOT="/c/Users/85254/WorkBuddy/2026-12-09-20-01-45"
FB="$ROOT/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
IMG="$ROOT/images/boot-probe.img"
LOG="$ROOT/probe-run.log"
TMP="$ROOT/.probe.tmp"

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

[ -f "$IMG" ] || die "找不到 $IMG，先跑 python build-probe.py"
say "镜像 $(basename "$IMG")  $(stat -c %s "$IMG") 字节"
say "     md5=$(md5sum "$IMG" | awk '{print $1}')"

WAIT="${PROBE_WAIT:-1800}"
say "===== 等待 fastboot 设备（最长 ${WAIT}s）====="
FOUND=0
for i in $(seq 1 "$WAIT"); do
  if "$FB" devices 2>/dev/null | tr -d '\r' | grep -q "fastboot"; then
    say "    发现: $("$FB" devices 2>/dev/null | tr -d '\r' | awk 'NF{print $1; exit}')  (t+${i}s)"
    FOUND=1; break
  fi
  [ $((i % 30)) -eq 0 ] && say "    t+${i}s 仍在等待…"
  sleep 1
done
[ "$FOUND" -eq 1 ] || die "等待 ${WAIT}s 仍无 fastboot 设备"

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
[ "$OK" -eq 5 ] || die "链路不健康（$OK/5），拒绝写入"

say "===== 电量 / 电压 ====="
timeout 15 "$FB" getvar battery-voltage 2>&1 | tr -d '\r' | grep -i voltage | sed 's/^/    /' | tee -a "$LOG"

say "===== 刷入探针镜像 ====="
fb_run 400 "flash boot" flash boot "$IMG"

say "===== 重启 ====="
fb_run 60 "reboot" reboot

rm -f "$TMP"
say "########## 刷写完成，观察 USB ##########"
