#!/usr/bin/env bash
# 用 -S 128M 分块完整写入 userdata（修复 47% 截断 bug），刷 boot，重启，观测
cd "C:/Users/85254/WorkBuddy/2026-12-09-20-01-45" || exit 1
FB="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
ADB="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/adb.exe"
LOG="fullwrite.log"
: > "$LOG"
say() { echo "$(date +%H:%M:%S)  $*" | tee -a "$LOG"; }

IMG="images/xiaomi-lmi.img"
IMGSZ=$(stat -c %s "$IMG")
say "===== 目标镜像 $IMGSZ 字节 ($((IMGSZ/1048576)) MiB) ====="

# 1) 修 boot-nodisp 的 header dtb_size 字段，使其与实际 FDT 长度一致
say "===== 0/4 校正 boot-nodisp.img 的 dtb_size 字段 ====="
python3 - <<'PY' 2>&1 | tee -a "$LOG"
import struct
p="images/boot-nodisp.img"
d=bytearray(open(p,'rb').read())
ks,rs,ss,pg = struct.unpack_from("<I",d,8)[0], struct.unpack_from("<I",d,0x10)[0], struct.unpack_from("<I",d,0x18)[0], struct.unpack_from("<I",d,0x24)[0]
do = pg + ((ks+pg-1)//pg)*pg + ((rs+pg-1)//pg)*pg + ((ss+pg-1)//pg)*pg
i = d.find(b"\xd0\x0d\xfe\xed", do)
tot = struct.unpack_from(">I", d, i+4)[0]
old = struct.unpack_from("<I", d, 0x670)[0]
struct.pack_into("<I", d, 0x670, tot)
open(p,'wb').write(bytes(d))
print("dtb_size: %d -> %d (实际 FDT)" % (old, tot))
PY

# 2) 等 fastboot
say "===== 1/4 等 fastboot（最长 5 分钟）====="
for i in $(seq 1 60); do
  if "$FB" devices 2>/dev/null | grep -q fastboot; then say "fastboot: $("$FB" devices 2>/dev/null | tr -d '\r' | awk '{print $1}')"; break; fi
  [ $((i % 15)) -eq 0 ] && say "  t+${i}s 等 fastboot…"
  sleep 5
done
if ! "$FB" devices 2>/dev/null | grep -q fastboot; then say "✗ 5 分钟内没有 fastboot，退出"; exit 2; fi

# 3) 分块完整刷 userdata
say "===== 2/4 刷 userdata（-S 128M 分块，共约 $((IMGSZ/134217728+1)) 块）====="
if "$FB" -S 128M flash userdata "$IMG" 2>&1 | tee -a "$LOG" | grep -qE "FAILED|error"; then
  say "  ✗ 第一次失败，重试一次…"
  sleep 3
  "$FB" -S 128M flash userdata "$IMG" 2>&1 | tee -a "$LOG" | tail -5
fi
say "  userdata 刷写结束"

# 4) 刷 boot
say "===== 3/4 刷 boot（禁用显示 dtb + BUZZ 心跳）====="
"$FB" flash boot images/boot-nodisp.img 2>&1 | tee -a "$LOG" | tail -5

# 5) 重启
say "===== 4/4 重启并观测 420 秒 ====="
"$FB" reboot 2>&1 | tee -a "$LOG" | tail -3
say ">>> 如果成功，手机会震 2-4 下（BUZZ 1 进 initramfs / BUZZ 4 switch_root / 上游自带一次）<<<"

prev=""
for i in $(seq 1 140); do
  a=$("$ADB" devices 2>/dev/null | awk 'NR>1&&NF{printf "%s(%s)",$1,$2}')
  f=$("$FB" devices 2>/dev/null | awk 'NF{printf "%s",$1}')
  ping -n 1 -w 700 172.16.42.1 >/dev/null 2>&1 && p="UP" || p=""
  cur="adb=[${a}] fb=[${f}] ping=[${p}]"
  if [ "$cur" != "$prev" ]; then say "t+$((i*3))s $cur"; prev="$cur"; fi
  [ $((i % 20)) -eq 0 ] && say "t+$((i*3))s 心跳 ${cur}"
  [ -n "$a" ] && { say "★★★ ADB 通了 ★★★"; break; }
  [ "$p" = "UP" ] && { say "★★★ PING 172.16.42.1 通了 ★★★"; break; }
  sleep 3
done

say "===== 观测结束 ====="
say "adb: [$("$ADB" devices 2>/dev/null | tr -d '\r' | tr '\n' ' ')]"
say "fb : [$("$FB" devices 2>/dev/null | tr -d '\r' | tr '\n' ' ')]"
ping -n 1 -w 900 172.16.42.1 >/dev/null 2>&1 && say "ping 172.16.42.1 = OK" || say "ping 172.16.42.1 = 不通"
