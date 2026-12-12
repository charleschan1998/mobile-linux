#!/bin/bash
# ============================================================
# decisive.sh — 决定性实验：把 OrangeFox 刷进 recovery 分区后正常重启
#   目的: 绕开可能坏掉的 `fastboot boot`，用真实 flash 路径验证
#         "这台机器还能不能启动一个内核 + 起 adb"
#   成功 → 抓 pstore/dmesg/cmdline，反推 pmOS 内核死因
#   失败 → 硬件级问题，收手
# ============================================================
HERE="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45"
FB="$HERE/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
FBP="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/fastboot.exe"
ADB="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/adb.exe"
LOG="$HERE/decisive.log"
: > "$LOG"
say(){ echo "$(date '+%H:%M:%S')  $*" | tee -a "$LOG"; }

say "===== 等 fastboot ====="
DEV=""
for i in $(seq 1 900); do
  D=$("$FB" devices 2>/dev/null | awk 'NF && $1!="????????????"{print $1; exit}')
  if [ -n "$D" ]; then DEV="$D"; break; fi
  [ $((i % 30)) -eq 0 ] && say "t+${i}s 等 fastboot…"
  sleep 1
done
if [ -z "$DEV" ]; then say "超时：没等到 fastboot"; exit 10; fi
say "fastboot: $DEV   电压=$("$FB" getvar battery-voltage 2>&1 | grep -oE '[0-9]{4}' | head -1)mV"

say "===== 刷 OrangeFox 到 recovery 分区 ====="
"$FB" flash recovery "$HERE/ofox-lmi.img" 2>&1 | tr -d '\r' | tail -4 | sed 's/^/  /' | tee -a "$LOG"
RC=${PIPESTATUS[0]}
say "flash 返回码: $RC"
if [ "$RC" != "0" ]; then say "刷写失败，终止"; exit 12; fi

say "===== 重启进 recovery（三种写法依次尝试）====="
"$FBP" reboot recovery 2>&1 | tr -d '\r' | sed 's/^/  [A] /' | tee -a "$LOG"
sleep 2
if [ -n "$("$FB" devices 2>/dev/null)" ]; then
  "$FB" oem reboot-recovery 2>&1 | tr -d '\r' | sed 's/^/  [B] /' | tee -a "$LOG"
  sleep 2
fi
if [ -n "$("$FB" devices 2>/dev/null)" ]; then
  "$FB" reboot 2>&1 | tr -d '\r' | sed 's/^/  [C] /' | tee -a "$LOG"
  say "  (只发了普通 reboot，可能进系统而不是 recovery)"
fi

say "===== 240 秒盯 adb / fastboot ====="
prev=""; hit=""
for i in $(seq 1 240); do
  a=$("$ADB" devices 2>/dev/null | awk 'NR>1&&NF{printf "%s(%s) ",$1,$2}')
  f=$("$FB" devices 2>/dev/null | awk 'NF{printf "%s ",$1}')
  cur="adb=[${a}] fb=[${f}]"
  if [ "$cur" != "$prev" ]; then say "t+${i}s  $cur"; prev="$cur"; [ -n "$a" ] && hit=1; fi
  [ $((i % 40)) -eq 0 ] && say "t+${i}s  心跳 $( [ -n "$hit" ] && echo 'adb已通' || echo '无adb' )"
  [ -n "$hit" ] && break
  sleep 1
done

if [ -z "$hit" ]; then
  say "===== 结论: NO_ADB —— 刷 recovery + 正常重启后仍无 adb ====="
  say "说明这台机器当前无法启动任何内核 → 硬件级问题（供电/显示子系统）"
  exit 20
fi

say "===== adb 已通，抓崩溃现场 ====="
mkdir -p "$HERE/dump"
"$ADB" devices -l 2>&1 | tr -d '\r' | sed 's/^/  /' | tee -a "$LOG"
for f in /proc/cmdline /proc/version /sys/fs/pstore/console-ramoops-0 /proc/last_kmsg; do
  out="$HERE/dump/$(echo "$f" | tr '/' '_')"
  "$ADB" shell "cat $f" 2>/dev/null | tr -d '\r' > "$out"
  sz=$(wc -c < "$out" 2>/dev/null)
  say "  $f -> $(basename "$out")  ${sz} 字节"
done
"$ADB" shell "ls -la /sys/fs/pstore/ 2>/dev/null" 2>&1 | tr -d '\r' | sed 's/^/  pstore: /' | tee -a "$LOG"
"$ADB" shell "dmesg" 2>/dev/null | tr -d '\r' > "$HERE/dump/dmesg.txt"
say "  dmesg 行数: $(wc -l < "$HERE/dump/dmesg.txt")"
"$ADB" shell "cat /proc/partitions" 2>/dev/null | tr -d '\r' > "$HERE/dump/partitions.txt"
say "  分区表已存 dump/partitions.txt"
say "===== 完成 ====="
