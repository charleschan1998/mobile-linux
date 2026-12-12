#!/bin/bash
# ============================================================
# auto-run2.sh — 电量已确认(4416mV)，跳过 soc 判定，直接测启动
# 观测通道: fastboot / adb / Windows PnP 里的 0525:a4a2 (pmOS RNDIS)
# ============================================================
HERE="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45"
FB="$HERE/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
FB2="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/fastboot.exe"
ADB="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/adb.exe"
PS="/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
LOG="$HERE/auto-run2.log"
: > "$LOG"
say(){ echo "$(date '+%H:%M:%S')  $*" | tee -a "$LOG"; }

D=$("$FB" devices 2>/dev/null | awk 'NF{print $1; exit}')
if [ -z "$D" ]; then
  D=$("$FB2" devices 2>/dev/null | awk 'NF{print $1; exit}'); [ -n "$D" ] && FB="$FB2"
fi
if [ -z "$D" ]; then say "当前无 fastboot 设备"; exit 10; fi
say "fastboot 设备: $D"

say "===== 下发 fastboot boot images/boot-buzz.img ====="
"$FB" boot "$HERE/images/boot-buzz.img" 2>&1 | tr -d '\r' | sed 's/^/  /' | tee -a "$LOG"
say "✓ 镜像已下发（若返回 OKAY，说明引导器已接收并从 RAM 启动）"
say ">>> 接下来 ~20 秒内手机会震 4 下，间隔约 1 秒。请留意 <<<"
say "开始 150 秒观测：fastboot/adb 每 1 秒，PnP(0525) 每 15 秒"

prev=""
hit=""
pnp_seen=""
for i in $(seq 1 150); do
  a=$("$ADB" devices 2>/dev/null | awk 'NR>1&&NF{printf "%s %s;",$1,$2}')
  f=$("$FB" devices 2>/dev/null | awk 'NF{printf "%s;",$1}')
  cur="adb=[${a}] fb=[${f}]"
  if [ "$cur" != "$prev" ]; then say "t+${i}s  $cur"; prev="$cur"; [ -n "$a$f" ] && hit=1; fi

  if [ $((i % 15)) -eq 0 ]; then
    p=$("$PS" -NoProfile -Command "(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { \$_.InstanceId -match 'VID_0525|VID_18D1|VID_2717|VID_05C6' } | ForEach-Object { \$_.InstanceId.Split('\\')[1] }) -join ','" 2>/dev/null | tr -d '\r')
    if [ -n "$p" ]; then say "t+${i}s  PnP检测到: $p"; pnp_seen="$p"; fi
  fi
  [ $((i % 30)) -eq 0 ] && say "t+${i}s  心跳 $( { [ -n "$hit" ] || [ -n "$pnp_seen" ]; } && echo '已枚举' || echo '仍无设备' )"
  sleep 1
done

say "===== 结论 ====="
if [ -n "$pnp_seen" ]; then
  say "PnP 看到设备: $pnp_seen"
fi
if [ -n "$hit" ] || [ -n "$pnp_seen" ]; then
  say "USB_ENUM_OK —— 内核起来了。"
  "$ADB" devices -l 2>&1 | sed 's/^/  /' | tee -a "$LOG"
  say "若枚举为 0525a4a2，则是 pmOS RNDIS，下一步配 172.16.42.2 并 ssh charleschan@172.16.42.1"
else
  say "USB_NONE —— 内核启动后 150 秒无任何 USB 枚举。"
fi
