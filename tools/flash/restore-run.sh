#!/usr/bin/env bash
# 官方 dtbo + 官方 vbmeta 复原 → 再刷 diag 引导镜像 → 引导并监控
# 目的：消除「dtbo 分区被写坏」这个变量，验证分区引导是否恢复。
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FB="$ROOT/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
STOCK="$ROOT/stock/lmi_images_V12.5.4.0.RJKCNXM_20210813.0000.00_11.0_cn/images"
DTBO="$STOCK/dtbo.img"
VBMETA="$STOCK/vbmeta.img"
BOOT="$ROOT/images/boot-diag-avb.img"
LOG="$ROOT/restore-run.log"
WAIT="${RESTORE_WAIT:-1800}"

say() { echo "$(date +%H:%M:%S)  $*" | tee -a "$LOG" >&2; }
die() { say "!! $*"; exit 1; }

: > "$LOG"

# ---------- 0. 本地预检（不碰设备） ----------
for f in "$DTBO" "$VBMETA" "$BOOT"; do
    [ -f "$f" ] || die "缺文件：$f"
done
DSZ=$(stat -c %s "$DTBO"); VSZ=$(stat -c %s "$VBMETA"); BSZ=$(stat -c %s "$BOOT")
[ "$DSZ" = "33554432" ] || die "dtbo 大小 $DSZ != 33554432"
[ "$VSZ" = "8192" ]     || die "vbmeta 大小 $VSZ != 8192"
[ "$BSZ" = "134217728" ] || die "boot 大小 $BSZ != 134217728"
say "官方 dtbo    $DSZ 字节  md5=$(md5sum "$DTBO"   | awk '{print $1}')"
say "官方 vbmeta  $VSZ 字节  md5=$(md5sum "$VBMETA" | awk '{print $1}')"
say "diag  boot   $BSZ 字节  md5=$(md5sum "$BOOT"   | awk '{print $1}')"

# 官方 dtbo 结构自检：20 条、id/rev/custom 全 0
python - "$DTBO" <<'PY' || die "dtbo 结构自检失败"
import struct,sys
d=open(sys.argv[1],'rb').read(1024)
magic,tot,hs,es,ec,eo,ps,ver=struct.unpack('>8I',d[:32])
assert magic==0xd7b7ab1e, 'magic 错'
assert ec==20, f'条目数 {ec} != 20'
for i in range(ec):
    sz,off,idv,rev,cus=struct.unpack('>5I',d[eo+i*es:eo+i*es+20])
    assert idv==0 and rev==0 and cus==0, f'条目 {i} id/rev/custom 非 0'
print(f'dtbo 结构 OK: total={tot} 条目={ec} page={ps}')
PY

# ---------- 1. 等待设备 ----------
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
case "$PROD" in *lmi*) ;; *) die "product 不是 lmi，中止（零写入）";; esac

say "===== 链路健康检查（5 次）====="
BAD=0
for i in 1 2 3 4 5; do
    T0=$(date +%s%N)
    R=$(timeout 10 "$FB" getvar product 2>&1 | tr -d '\r')
    T1=$(date +%s%N); MS=$(( (T1-T0)/1000000 ))
    if echo "$R" | grep -qi lmi && [ "$MS" -lt 4000 ]; then
        say "  $i/5  OK  ${MS}ms"
    else
        say "  $i/5  FAIL  ${MS}ms"; BAD=$((BAD+1))
    fi
done
[ "$BAD" -eq 0 ] || die "链路不健康（$BAD/5），中止（零写入）"

say "===== 分区大小确认 ====="
for p in dtbo vbmeta boot; do
    timeout 20 "$FB" getvar "partition-size:$p" 2>&1 | tr -d '\r' | grep -i "partition-size" | tee -a "$LOG"
done

flash_one() {  # $1=分区名  $2=文件  $3=期望字节
    say "----- 刷入 $1 ($(basename "$2"), $3 字节) -----"
    timeout 300 "$FB" flash "$1" "$2" 2>&1 | tr -d '\r' | tee -a "$LOG" | grep -E "Sending|Writing|Finished|FAILED" || die "$1 刷入失败"
    sleep 2
}

flash_one dtbo   "$DTBO"   "$DSZ"
flash_one vbmeta "$VBMETA" "$VSZ"
flash_one boot   "$BOOT"   "$BSZ"

say "===== reboot bootloader（清 ABL 保护态）====="
timeout 30 "$FB" reboot bootloader 2>&1 | tr -d '\r' | tee -a "$LOG" | head -2
sleep 8
for i in $(seq 1 20); do
    if timeout 8 "$FB" devices 2>/dev/null | tr -d '\r' | grep -q fastboot; then
        say "t+$((i*2))s 已重新枚举"; break
    fi
    sleep 2
done

say "===== fastboot reboot（正常引导）====="
timeout 30 "$FB" reboot 2>&1 | tr -d '\r' | tee -a "$LOG" | head -2

# ---------- 2. 引导监控：ping + telnet 23 ----------
say "===== 引导监控（最长 240s）====="
OK=0
for i in $(seq 1 80); do
    P="down"; ping -n 1 -w 400 172.16.42.1 >/dev/null 2>&1 && P="up"
    T=$(python -c "
import socket,sys
s=socket.socket(); s.settimeout(1.2)
try:
    s.connect(('172.16.42.1',23)); print('open')
except Exception: print('closed')
finally: s.close()
" 2>/dev/null)
    if [ "$P" = "up" ] || [ "$T" = "open" ]; then
        say "t+$((i*3))s  ping=$P  telnet23=$T"
        OK=1; break
    fi
    [ $((i % 10)) -eq 0 ] && say "t+$((i*3))s  ping=$P  telnet23=$T  仍在等…"
    sleep 3
done

if [ "$OK" = "1" ]; then
    say "===== 设备网络已起来 ====="
    sleep 5
    python "$ROOT/lmi_telnet.py" "echo HELLO_FROM_BOARD; uname -a; cat /proc/uptime" 2>&1 | tee -a "$LOG" | tail -20
else
    say "===== 240s 内未检测到网络（ping 与 telnet 均无）====="
    say "下一步：fastboot 里刷回官方 boot.img，验证分区引导本身是否通"
fi
