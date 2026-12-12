#!/usr/bin/env bash
# 读回校验：内存引导（已知可用的 boot-diag.img）→ telnet shell → dd 读回分区做比对
# 不写任何分区。目的：确认 fastboot flash 到底有没有真的写进 boot/dtbo 分区。
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FB="$ROOT/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
IMG="$ROOT/images/boot-diag.img"          # 已验证可 fastboot boot 的镜像
LOG="$ROOT/readback-run.log"
WAIT="${RB_WAIT:-900}"

say() { echo "$(date +%H:%M:%S)  $*" | tee -a "$LOG" >&2; }
die() { say "!! $*"; exit 1; }
port_open() { python -c "
import socket,sys
s=socket.socket(); s.settimeout(1.5)
try: s.connect(('172.16.42.1',$1)); sys.exit(0)
except Exception: sys.exit(1)
finally: s.close()" 2>/dev/null; }

: > "$LOG"
[ -f "$IMG" ] || die "缺 $IMG"
say "内存引导镜像 $(basename "$IMG")  $(stat -c %s "$IMG") 字节  md5=$(md5sum "$IMG" | awk '{print $1}')"

say "===== 等待 fastboot（最长 ${WAIT}s）====="
FOUND=0
for i in $(seq 1 "$WAIT"); do
    if timeout 8 "$FB" devices 2>/dev/null | tr -d '\r' | grep -q fastboot; then FOUND=1; say "t+${i}s 已进入 fastboot"; break; fi
    [ $((i % 30)) -eq 0 ] && say "t+${i}s 仍在等待…"
    sleep 1
done
[ "$FOUND" = "1" ] || die "无 fastboot 设备"

PROD=$(timeout 15 "$FB" getvar product 2>&1 | tr -d '\r' | sed -n 's/^product: *//p' | head -1)
BV=$(timeout 15 "$FB" getvar battery-voltage 2>&1 | tr -d '\r' | sed -n 's/^battery-voltage: *//p' | head -1)
say "product=${PROD:-<空>}  battery-voltage=${BV:-<空>}"
case "$PROD" in *lmi*) ;; *) die "product 不是 lmi，中止";; esac

say "===== 链路健康（5 次）====="
BAD=0
for i in 1 2 3 4 5; do
    T0=$(date +%s%N); R=$(timeout 10 "$FB" getvar product 2>&1 | tr -d '\r'); T1=$(date +%s%N)
    MS=$(( (T1-T0)/1000000 ))
    if echo "$R" | grep -qi lmi && [ "$MS" -lt 4000 ]; then say "  $i/5 OK ${MS}ms"; else say "  $i/5 FAIL ${MS}ms"; BAD=$((BAD+1)); fi
done
[ "$BAD" -eq 0 ] || die "链路不健康，中止"

say "===== 内存引导（不写分区）====="
timeout 400 "$FB" boot "$IMG" 2>&1 | tr -d '\r' | tee -a "$LOG" | grep -E "Sending|Booting|Finished|FAILED" || true

say "===== 等 RNDIS 枚举（最长 120s）====="
for i in $(seq 1 120); do
    N=$(powershell.exe -NoProfile -Command "(Get-PnpDevice -PresentOnly | Where-Object { \$_.InstanceId -match 'VID_0525' } | Measure-Object).Count" 2>/dev/null | tr -d '\r\n ')
    if [ -n "${N:-}" ] && [ "${N:-0}" != "0" ]; then say "  t+${i}s RNDIS 已枚举（$N）"; break; fi
    [ $((i % 15)) -eq 0 ] && say "  t+${i}s 还没 RNDIS…"
    sleep 1
done

say "===== 等 172.16.42.x 地址 ====="
for i in $(seq 1 60); do
    ipconfig 2>/dev/null | grep -q "172\.16\.42\." && { say "  t+${i}s 本机已拿到 172.16.42.x"; break; }
    [ $((i % 15)) -eq 0 ] && say "  t+${i}s 还没地址…"
    sleep 1
done

say "===== 等 telnet 23 ====="
OK=0
for i in $(seq 1 60); do
    if port_open 23; then say "  t+${i}s telnet 就绪"; OK=1; break; fi
    sleep 1
done
[ "$OK" = "1" ] || die "telnet 没起来"

say "===== 采集 1：环境与分区映射 ====="
python "$ROOT/lmi_telnet.py" run --timeout 40 \
  "cat /proc/cmdline" \
  "uname -a; cat /proc/uptime" \
  "ls /dev/block/ 2>/dev/null | head -20" \
  "ls /dev/block/by-name 2>/dev/null | head -80" \
  "for f in /sys/class/power_supply/*/; do echo -n \"\$f \"; cat \$f/voltage_now 2>/dev/null; done" \
  2>&1 | tee -a "$LOG"

say "===== 采集 2：boot 分区末尾 AVB footer（决定躺在里面的是哪个镜像）====="
python "$ROOT/lmi_telnet.py" run --timeout 90 \
  "M=\$(cat /sys/class/block/sde50/dev); echo dev=\$M; rm -f /tmp/b50; mknod /tmp/b50 b \${M%:*} \${M#*:} && echo mknod-ok" \
  "cat /sys/class/block/sde50/size" \
  "dd if=/tmp/b50 bs=1 skip=134217664 count=64 2>/dev/null | od -A d -t x1z" \
  "dd if=/tmp/b50 bs=1 count=32 2>/dev/null | od -A d -t x1z" \
  2>&1 | tee -a "$LOG"

say "===== 采集 3：dtbo 头部 + vbmeta 头部 ====="
python "$ROOT/lmi_telnet.py" run --timeout 90 \
  "M=\$(cat /sys/class/block/sde47/dev); rm -f /tmp/b47; mknod /tmp/b47 b \${M%:*} \${M#*:} && echo mknod-ok; cat /sys/class/block/sde47/size" \
  "dd if=/tmp/b47 bs=1 count=32 2>/dev/null | od -A d -t x1z" \
  2>&1 | tee -a "$LOG"

say "===== 采集 4：boot 分区全量 md5（128MiB，耐心）====="
python "$ROOT/lmi_telnet.py" run --timeout 300 \
  "dd if=/tmp/b50 bs=1M count=128 2>/dev/null | md5sum" \
  2>&1 | tee -a "$LOG"

say "===== 采集完毕：shell 仍在线，可继续下发命令 ====="
say "预期：官方 boot.img md5 = 887fec13def2151022c6253b36d6c62d"
say "预期：diag  boot    md5 = 52957184 字节（footer original_image_size）"
