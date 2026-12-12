#!/bin/bash
# ============================================================
# decisive2.sh — 无歧义版：OrangeFox 刷进 boot 分区 → reboot
#   观测: PnP(设备管理器) + adb + fastboot，三重，避免假阴性
#   成功 → 说明能跑内核 → 接着刷 pmOS
#   失败 → 硬件级结论
# ============================================================
HERE="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45"
FB="$HERE/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
ADB="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/adb.exe"
PS="/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
LOG="$HERE/decisive2.log"
: > "$LOG"
say(){ echo "$(date '+%H:%M:%S')  $*" | tee -a "$LOG"; }

say "===== 等 fastboot ====="
for i in $(seq 1 900); do
  D=$("$FB" devices 2>/dev/null | awk 'NF && $1!="????????????"{print $1; exit}')
  [ -n "$D" ] && { DEV="$D"; break; }
  [ $((i % 30)) -eq 0 ] && say "t+${i}s 等 fastboot…"
  sleep 1
done
[ -z "$DEV" ] && { say "超时：没等到 fastboot"; exit 10; }
say "fastboot: $DEV  电压=$("$FB" getvar battery-voltage 2>&1|grep -oE '[0-9]{4}'|head -1)mV"

say "===== 刷 OrangeFox 到 boot 分区 ====="
"$FB" flash boot "$HERE/ofox-lmi.img" 2>&1 | tr -d '\r' | tail -4 | sed 's/^/  /' | tee -a "$LOG"
say "--- 刷完立刻看设备管理器（此时应仍为 fastboot）---"
"$PS" -NoProfile -Command "(Get-PnpDevice -PresentOnly | ? { \$_.InstanceId -match 'VID_18D1|VID_2717' } | % { \$_.InstanceId.Split('\\')[1] }) -join ','" 2>/dev/null | tr -d '\r'

say "===== 正常 reboot ====="
"$FB" reboot 2>&1 | tr -d '\r' | sed 's/^/  /' | tee -a "$LOG"

say "===== 300 秒三重观测 ====="
say "    (adb / fastboot / 设备管理器 PnP，每 5 秒看一次 PnP)"
prev=""; hit=""; pnpall=""
for i in $(seq 1 300); do
  a=$("$ADB" devices 2>/dev/null | awk 'NR>1&&NF{printf "%s(%s) ",$1,$2}')
  f=$("$FB" devices 2>/dev/null | awk 'NF{printf "%s ",$1}')
  cur="adb=[${a}] fb=[${f}]"
  if [ "$cur" != "$prev" ]; then say "t+${i}s  $cur"; prev="$cur"; fi
  [ -n "$a" ] && hit="adb"

  if [ $((i % 5)) -eq 0 ]; then
    p=$("$PS" -NoProfile -Command "(Get-PnpDevice -PresentOnly | ? { \$_.InstanceId -match 'VID_0525|VID_18D1|VID_2717|VID_05C6' } | % { \$_.InstanceId.Split('\\')[1] }) -join ','" 2>/dev/null | tr -d '\r')
    if [ -n "$p" ] && [ "$p" != "$pnpall" ]; then
      say "t+${i}s  ★PnP 出现设备: $p"; pnpall="$p"; hit="${hit:-pnp}"
    fi
  fi
  [ $((i % 50)) -eq 0 ] && say "t+${i}s  心跳 $( [ -n "$hit" ] && echo \"已枚举($hit)\" || echo '三重观测全空' )"
  [ -n "$hit" ] && break
  sleep 1
done

say "===== 结论 ====="
if [ -z "$hit" ]; then
  say "ALL_DEAD —— OrangeFox 刷进 boot 分区后正常重启，300 秒内"
  say "  adb / fastboot / 设备管理器 三重观测全部为空。"
  say "  这台机器当前无法启动任何内核 → 硬件级故障（供电/显示子系统）"
  exit 20
fi
say "ALIVE —— 观测到: $hit"
if [ "$hit" = "pnp" ] && [ -z "$pnpall" ]; then :; fi
say "PnP 记录: $pnpall"
say "--- adb 详情 ---"
"$ADB" devices -l 2>&1 | tr -d '\r' | sed 's/^/  /' | tee -a "$LOG"

if [ -n "$a" ]; then
  say "===== 抓现场 ====="
  mkdir -p "$HERE/dump"
  for f in /proc/cmdline /sys/fs/pstore/console-ramoops-0 /proc/last_kmsg; do
    o="$HERE/dump/$(echo "$f"|tr '/' '_')"
    "$ADB" shell "cat $f" 2>/dev/null | tr -d '\r' > "$o"
    say "  $f -> $(wc -c < "$o") 字节"
  done
  "$ADB" shell "dmesg" 2>/dev/null | tr -d '\r' > "$HERE/dump/dmesg_orange.txt"
  say "  dmesg $(wc -l < "$HERE/dump/dmesg_orange.txt") 行"
  "$ADB" shell "ls -la /sys/fs/pstore/" 2>&1 | tr -d '\r' | sed 's/^/  /' | tee -a "$LOG"
fi
say "===== 完成 ====="
