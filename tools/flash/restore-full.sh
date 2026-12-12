#!/bin/bash
# ============================================================
# restore-full.sh — 完整还原原厂（boot + recovery + misc）→ 给足 8 分钟
#   目的: 用最保守的路径判断这台机器还能不能启动 MIUI
#   若连原厂 MIUI 都起不来 → 硬件级结论
# ============================================================
HERE="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45"
FB="$HERE/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
ADB="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/adb.exe"
LOG="$HERE/restore-full.log"
: > "$LOG"
say(){ echo "$(date '+%H:%M:%S')  $*" | tee -a "$LOG"; }

say "===== 等 fastboot（最长 10 分钟）====="
DEV=""
for i in $(seq 1 600); do
  D=$("$FB" devices 2>/dev/null | awk 'NF && $1!="????????????"{print $1; exit}')
  [ -n "$D" ] && { DEV="$D"; break; }
  [ $((i % 30)) -eq 0 ] && say "t+${i}s 等 fastboot…"
  sleep 1
done
[ -z "$DEV" ] && { say "=== 超时：10 分钟内没等到 fastboot ==="; exit 10; }
say "fastboot: $DEV  电压=$("$FB" getvar battery-voltage 2>&1|grep -oE '[0-9]{4}'|head -1)mV"

say "===== 1/3 还原原厂 misc（修 BCB 标志位）====="
"$FB" flash misc "$HERE/backup/misc.img" 2>&1 | tr -d '\r' | tail -3 | sed 's/^/  /' | tee -a "$LOG"

say "===== 2/3 还原原厂 boot（128MB 完整分区转储）====="
"$FB" flash boot "$HERE/backup/boot-android-original.img" 2>&1 | tr -d '\r' | tail -3 | sed 's/^/  /' | tee -a "$LOG"

say "===== 3/3 还原原厂 recovery ====="
"$FB" flash recovery "$HERE/backup/recovery-original.img" 2>&1 | tr -d '\r' | tail -3 | sed 's/^/  /' | tee -a "$LOG"

say "===== 清 userdata（让 MIUI 自己重建 f2fs）====="
"$FB" erase userdata 2>&1 | tr -d '\r' | tail -2 | sed 's/^/  /' | tee -a "$LOG"

say "===== 重启进系统 ====="
"$FB" reboot 2>&1 | tr -d '\r' | sed 's/^/  /' | tee -a "$LOG"

say "===== 给足 480 秒（MIUI 首启动要重建文件系统，慢）====="
prev=""; seen=""
for i in $(seq 1 480); do
  a=$("$ADB" devices 2>/dev/null | awk 'NR>1&&NF{printf "%s(%s) ",$1,$2}')
  f=$("$FB" devices 2>/dev/null | awk 'NF{printf "%s ",$1}')
  cur="adb=[${a}] fb=[${f}]"
  if [ "$cur" != "$prev" ]; then say "t+${i}s  $cur"; prev="$cur"; fi
  [ -n "$a" ] && seen="adb"
  [ $((i % 60)) -eq 0 ] && say "t+${i}s  心跳 $( [ -n "$seen" ] && echo adb已通 || echo 'adb仍空（PnP另见表 pnp-watch.log）' )"
  [ -n "$seen" ] && break
  sleep 1
done

say "===== 结论 ====="
if [ -n "$seen" ]; then
  say "MIUI_ALIVE —— 原厂系统起来了，adb 已通。"
  "$ADB" devices -l 2>&1 | tr -d '\r' | sed 's/^/  /' | tee -a "$LOG"
else
  say "MIUI_DEAD —— 原厂 boot+recovery+misc 全部还原、userdata 清空，480 秒后 adb 仍空。"
  say "  请配合查看 pnp-watch.log: 若 PnP 也全程无 2717/18D1 设备 → 判定硬件故障"
fi
