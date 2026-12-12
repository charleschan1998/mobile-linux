#!/bin/bash
# ============================================================
# auto-run.sh — 等 fastboot → 读电量 → 电量够就 boot 震动心跳镜像 → 盯 USB
# 全程无需交互，一次跑完
# ============================================================
HERE="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45"
FB="$HERE/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
FB2="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/fastboot.exe"
ADB="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/adb.exe"
LOG="$HERE/auto-run.log"
: > "$LOG"
say(){ echo "$(date '+%H:%M:%S')  $*" | tee -a "$LOG"; }

say "===== 等待 fastboot 出现（最长 15 分钟，每秒探测）====="
DEV=""
for i in $(seq 1 900); do
  D=$("$FB" devices 2>/dev/null | awk 'NF{print $1; exit}')
  if [ -z "$D" ]; then D=$("$FB2" devices 2>/dev/null | awk 'NF{print $1; exit}'); [ -n "$D" ] && FB="$FB2"; fi
  if [ -n "$D" ]; then DEV="$D"; say "t+${i}s  发现 fastboot 设备: $D"; break; fi
  [ $((i % 30)) -eq 0 ] && say "t+${i}s  仍无设备…"
  sleep 1
done
if [ -z "$DEV" ]; then say "超时：15 分钟内没等到 fastboot，退出"; exit 10; fi

say "===== STEP A: 电池与分区状态 ====="
"$FB" getvar all 2>&1 | tr -d '\r' | grep -vE "^(< waiting|$)" > "$HERE/getvar-all.txt"
for v in battery-voltage battery-soc battery-temperature battery-status product variant \
         current-slot slot-count slot-successful:a slot-successful:b secure erase; do
  out=$("$FB" getvar "$v" 2>&1 | tr -d '\r' | grep -v "^$" | head -1 | sed 's/^[[:space:]]*//')
  say "  $v = ${out:-(不支持)}"
done

MV=$("$FB" getvar battery-voltage 2>&1 | tr -d '\r' | grep -oE "[0-9]{3,5}" | head -1)
SOC=$("$FB" getvar battery-soc 2>&1 | tr -d '\r' | grep -oE "[0-9]{1,3}" | head -1)
say "  解析: 电压=${MV:-?}mV 电量=${SOC:-?}%"

OK=1
[ -n "$MV" ] && [ "$MV" -lt 3700 ] 2>/dev/null && OK=0
[ -n "$SOC" ] && [ "$SOC" -lt 15 ] 2>/dev/null && OK=0
if [ "$OK" = "0" ]; then
  say "电量不足（电压<3.7V 或 电量<15%），不启动内核。请继续充电。"
  exit 11
fi
say "电量判定: 够用，继续"

say "===== STEP B: fastboot boot 震动心跳镜像 ====="
"$FB" boot "$HERE/images/boot-buzz.img" 2>&1 | tr -d '\r' | sed 's/^/  /' | tee -a "$LOG"
say "已下发 boot，进入 150 秒 USB 轮询"
say ">>> 此时手机应有 4 次震动（间隔约 1 秒），请注意感受 <<<"

prev=""
hit=""
for i in $(seq 1 150); do
  a=$("$ADB" devices 2>/dev/null | awk 'NR>1&&NF{printf "%s %s;",$1,$2}')
  f=$("$FB" devices 2>/dev/null | awk 'NF{printf "%s;",$1}')
  cur="adb=[${a}] fb=[${f}]"
  if [ "$cur" != "$prev" ]; then say "t+${i}s  $cur"; prev="$cur"; [ -n "$a$f" ] && hit=1; fi
  [ $((i % 30)) -eq 0 ] && say "t+${i}s  心跳 $( [ -n "$hit" ] && echo '已枚举' || echo '仍无设备' )"
  sleep 1
done

say "===== 结论 ====="
if [ -n "$hit" ]; then
  say "USB_ENUM_OK —— pmOS 内核起来了并枚举了 USB！"
  "$ADB" devices -l 2>&1 | sed 's/^/  /' | tee -a "$LOG"
else
  say "USB_NONE —— 内核启动后 150 秒仍无 USB 枚举。"
  say "结合震动有无可判定: 有震动=initramfs 跑了但 gadget 失败；无震动=内核没到 initramfs"
fi
