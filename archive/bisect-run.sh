#!/usr/bin/env bash
# 二分实验：刷官方 boot.img，判断「分区引导」这条链路本身是否还通。
# 全量 getvar 落盘（含 battery-voltage），USB 设备快照 diff，ping + telnet 三路监控。
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FB="$ROOT/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
STOCK="$ROOT/stock/lmi_images_V12.5.4.0.RJKCNXM_20210813.0000.00_11.0_cn/images"
IMG="$STOCK/boot.img"
LOG="$ROOT/bisect-run.log"
VAR="$ROOT/bisect-getvar.txt"
WAIT="${BISECT_WAIT:-900}"

say() { echo "$(date +%H:%M:%S)  $*" | tee -a "$LOG" >&2; }
die() { say "!! $*"; exit 1; }

: > "$LOG"
[ -f "$IMG" ] || die "缺官方 boot.img"
SZ=$(stat -c %s "$IMG")
[ "$SZ" = "134217728" ] || die "官方 boot 大小 $SZ != 134217728"
say "官方 boot.img  $SZ 字节  md5=$(md5sum "$IMG" | awk '{print $1}')"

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
PROD=$(timeout 15 "$FB" getvar product 2>&1 | tr -d '\r' | sed -n 's/^product: *//p' | head -1)
say "product = ${PROD:-<空>}"
case "$PROD" in *lmi*) ;; *) die "product 不是 lmi，中止（零写入）";; esac

say "===== 关键变量速查 ====="
for v in battery-voltage battery-soc-ok current-slot unlocked secure off-mode-charge variant max-download-size; do
    R=$(timeout 15 "$FB" getvar "$v" 2>&1 | tr -d '\r' | sed -n 's/^[a-z-]*: *//p' | head -1)
    say "  $v = ${R:-<无>}"
done

say "===== getvar all 全量落盘 → $VAR ====="
timeout 90 "$FB" getvar all > "$VAR" 2>&1
say "  行数 $(wc -l < "$VAR")"
grep -iE "battery|slot|unlock|secure|verity|serialno|hw-revision|secure-boot|token" "$VAR" | tr -d '\r' | tee -a "$LOG" | head -40

say "===== oem device-info ====="
timeout 20 "$FB" oem device-info 2>&1 | tr -d '\r' | tee -a "$LOG" | head -20

say "===== 链路健康检查（5 次）====="
BAD=0
for i in 1 2 3 4 5; do
    T0=$(date +%s%N); R=$(timeout 10 "$FB" getvar product 2>&1 | tr -d '\r'); T1=$(date +%s%N)
    MS=$(( (T1-T0)/1000000 ))
    if echo "$R" | grep -qi lmi && [ "$MS" -lt 4000 ]; then say "  $i/5  OK  ${MS}ms"; else say "  $i/5  FAIL  ${MS}ms"; BAD=$((BAD+1)); fi
done
[ "$BAD" -eq 0 ] || die "链路不健康（$BAD/5），中止（零写入）"

# USB 基线快照
say "===== USB 设备基线快照 ====="
powershell.exe -NoProfile -Command "Get-PnpDevice -PresentOnly | ForEach-Object { \$_.InstanceId }" 2>/dev/null | tr -d '\r' | sort > "$ROOT/bisect-usb-before.txt"
say "  基线设备数 $(wc -l < "$ROOT/bisect-usb-before.txt")"

say "===== 刷入官方 boot.img ====="
timeout 300 "$FB" flash boot "$IMG" 2>&1 | tr -d '\r' | tee -a "$LOG" | grep -E "Sending|Writing|Finished|FAILED" || die "flash 失败"
sleep 2

say "===== reboot bootloader（清 ABL 保护态）====="
timeout 30 "$FB" reboot bootloader 2>&1 | tr -d '\r' | tee -a "$LOG" | head -2
sleep 8
for i in $(seq 1 20); do
    if timeout 8 "$FB" devices 2>/dev/null | tr -d '\r' | grep -q fastboot; then say "t+$((i*2))s 已重新枚举"; break; fi
    sleep 2
done

say "===== fastboot reboot（正常引导官方内核）====="
timeout 30 "$FB" reboot 2>&1 | tr -d '\r' | tee -a "$LOG" | head -2

say "===== 监控 180s：USB 新设备 / ping / telnet23 ====="
NEWUSB=0
for i in $(seq 1 60); do
    powershell.exe -NoProfile -Command "Get-PnpDevice -PresentOnly | ForEach-Object { \$_.InstanceId }" 2>/dev/null | tr -d '\r' | sort > "$ROOT/bisect-usb-now.txt"
    D=$(comm -13 "$ROOT/bisect-usb-before.txt" "$ROOT/bisect-usb-now.txt" | grep -viE "ROOT_HUB|HID_DEVICE_SYSTEM|SWD" | head -5)
    P="down"; ping -n 1 -w 400 172.16.42.1 >/dev/null 2>&1 && P="up"
    T=$(python -c "
import socket
s=socket.socket(); s.settimeout(1.0)
try: s.connect(('172.16.42.1',23)); print('open')
except Exception: print('closed')
finally: s.close()" 2>/dev/null)
    if [ -n "$D" ]; then
        say "t+$((i*3))s  ★新 USB 设备: $(echo "$D" | tr '\n' ' ')"
        NEWUSB=1
    fi
    if [ "$P" = "up" ] || [ "$T" = "open" ]; then
        say "t+$((i*3))s  ping=$P telnet23=$T"; NEWUSB=2; break
    fi
    [ $((i % 10)) -eq 0 ] && say "t+$((i*3))s  ping=$P telnet23=$T 新USB=$( [ -n "$D" ] && echo yes || echo no ) 仍在等…"
    sleep 3
done

say "===== 结论 ====="
case "$NEWUSB" in
    2) say "网络起来了（ping/telnet 通）——分区引导 + 官方内核 OK" ;;
    1) say "出现了新的 USB 设备，但网络没起来 —— 内核跑到了 USB 枚举，说明分区引导是通的" ;;
    0) say "180s 内无任何新 USB 设备、无 ping —— 官方内核也没跑起来，问题不在镜像本身" ;;
esac
