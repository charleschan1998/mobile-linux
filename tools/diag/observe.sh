#!/usr/bin/env bash
# 观测 pmOS 是否起来：adb / fastboot / ping 172.16.42.1 / PnP 里的 0525:a4a2 RNDIS
cd "C:/Users/85254/WorkBuddy/2026-12-09-20-01-45" || exit 1
FB="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
ADB="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/adb.exe"
PS="/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
LOG="observe.log"
: > "$LOG"
say() { echo "$(date +%H:%M:%S)  $*" | tee -a "$LOG"; }

say "===== 观测开始（360 秒）====="
prev=""
for i in $(seq 1 120); do
  a=$("$ADB" devices 2>/dev/null | awk 'NR>1&&NF{printf "%s(%s)",$1,$2}')
  f=$("$FB" devices 2>/dev/null | awk 'NF{printf "%s",$1}')
  ping -n 1 -w 600 172.16.42.1 >/dev/null 2>&1 && p="UP" || p=""
  r=""
  if [ $((i % 2)) -eq 0 ]; then
    r=$("$PS" -NoProfile -Command "(Get-PnpDevice -PresentOnly | ? { \$_.InstanceId -match 'VID_0525' } | % { \$_.InstanceId.Split('\\')[-1] + ':' + \$_.FriendlyName }) -join ','" 2>/dev/null | tr -d '\r')
  fi
  cur="adb=[${a}] fb=[${f}] ping=[${p}] rndis=[${r}]"
  if [ "$cur" != "$prev" ]; then say "t+$((i*3))s $cur"; prev="$cur"; fi
  [ $((i % 20)) -eq 0 ] && say "t+$((i*3))s 心跳 adb=[$a] fb=[$f] ping=[$p]"
  [ -n "$a" ] && { say "★★★ ADB 通了 ★★★"; break; }
  [ "$p" = "UP" ] && { say "★★★ PING 172.16.42.1 通了 —— pmOS 起来了 ★★★"; break; }
  [ -n "$r" ] && say "★ 检测到 0525 RNDIS: $r"
  sleep 3
done
say "===== 观测结束 ====="
say "adb: [$("$ADB" devices 2>/dev/null | tr -d '\r' | tr '\n' ' ')]"
say "fb : [$("$FB" devices 2>/dev/null | tr -d '\r' | tr '\n' ' ')]"
ping -n 1 -w 900 172.16.42.1 >/dev/null 2>&1 && say "ping = OK" || say "ping = 不通"
say "--- 当前所有网卡 ---"
"$PS" -NoProfile -Command "Get-NetAdapter | Select-Object Name,InterfaceDescription,Status | Format-Table -AutoSize | Out-String -Width 160" 2>/dev/null | tr -d '\r' | tee -a "$LOG"
