#!/usr/bin/env bash
# 刷入结构正确的 128MiB boot 镜像，验证「分区引导」是否终于能起来。
# 关键点：flash 完成后先 reboot bootloader 清 ABL 保护态，再正常引导。
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FB="$ROOT/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
IMG="$ROOT/images/boot-diag-avb.img"
LOG="$ROOT/avb-run.log"
WAIT="${AVB_WAIT:-1800}"

say() { echo "$(date +%H:%M:%S)  $*" | tee -a "$LOG" >&2; }
die() { say "!! $*"; exit 1; }

: > "$LOG"
[ -f "$IMG" ] || die "缺 $IMG，请先跑 python build-bootimg-avb.py"
SZ=$(stat -c %s "$IMG" 2>/dev/null || echo 0)
[ "$SZ" = "134217728" ] || die "镜像大小 $SZ != 134217728"
MD5=$(md5sum "$IMG" | awk '{print $1}')
say "镜像 $IMG  $SZ 字节  md5=$MD5"

say "===== 等待 fastboot 设备（最长 ${WAIT}s）====="
FOUND=0
for i in $(seq 1 "$WAIT"); do
    if timeout 8 "$FB" devices 2>/dev/null | tr -d '\r' | grep -q fastboot; then
        FOUND=1; say "t+${i}s 设备已进入 fastboot"; break
    fi
    [ $((i % 30)) -eq 0 ] && say "t+${i}s 仍在等待…"
    sleep 1
done
[ "$FOUND" = "1" ] || die "等待 ${WAIT}s 仍无 fastboot 设备"

SN=$(timeout 10 "$FB" devices 2>/dev/null | tr -d '\r' | awk '{print $1}' | head -1)
say "序列号 = $SN"
[ -n "$SN" ] || die "读不到序列号"

PROD=$(timeout 15 "$FB" getvar product 2>&1 | tr -d '\r' | sed -n 's/^product: *//p' | head -1)
say "product = ${PROD:-<空>}"
case "$PROD" in
    *lmi*) ;;
    *) die "product 不是 lmi，中止（零写入）" ;;
esac

say "===== 链路健康检查（5 次）====="
BAD=0
for i in 1 2 3 4 5; do
    T0=$(date +%s%N)
    R=$(timeout 10 "$FB" getvar product 2>&1 | tr -d '\r')
    T1=$(date +%s%N)
    MS=$(( (T1 - T0) / 1000000 ))
    if echo "$R" | grep -qi lmi && [ "$MS" -lt 4000 ]; then
        say "  $i/5  OK  ${MS}ms"
    else
        say "  $i/5  FAIL  ${MS}ms"
        BAD=$((BAD + 1))
    fi
done
[ "$BAD" -eq 0 ] || die "链路不健康（$BAD/5 失败），中止（零写入）"

say "===== 刷入 boot（128MiB）====="
timeout 300 "$FB" flash boot "$IMG" 2>&1 | tr -d '\r' | tee -a "$LOG" | grep -E "Sending|Writing|Finished|FAILED" || die "flash 失败"
sleep 2

say "===== 回读校验 ====="
timeout 60 "$FB" getvar partition-size:boot 2>&1 | tr -d '\r' | grep -i partition-size || true

say "===== reboot bootloader（清 ABL 保护态）====="
timeout 30 "$FB" reboot bootloader 2>&1 | tr -d '\r' | tee -a "$LOG" | head -2
sleep 8

say "===== 等待重新枚举 ====="
for i in $(seq 1 20); do
    if timeout 8 "$FB" devices 2>/dev/null | tr -d '\r' | grep -q fastboot; then
        say "t+$((i*2))s 已重新枚举"
        break
    fi
    sleep 2
done

say "===== fastboot reboot（正常引导）====="
timeout 30 "$FB" reboot 2>&1 | tr -d '\r' | tee -a "$LOG" | head -2
say "已发出正常引导指令，请观察 USB 枚举"
