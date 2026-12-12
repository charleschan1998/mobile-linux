#!/bin/bash
# 每 3 秒探测一次 fastboot / adb，只在状态变化时记录，最长 45 分钟
HERE="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45"
FB="$HERE/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
ADB="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/adb.exe"
LOG="$HERE/device-watch.log"
prev="__init__"
for i in $(seq 1 900); do
  f=$("$FB" devices 2>/dev/null | awk 'NF{printf "%s ",$1}')
  a=$("$ADB" devices 2>/dev/null | awk 'NR>1&&NF{printf "%s(%s) ",$1,$2}')
  cur="fastboot:[${f}] adb:[${a}]"
  if [ "$cur" != "$prev" ]; then
    echo "$(date '+%H:%M:%S')  $cur" >> "$LOG"
    prev="$cur"
  fi
  sleep 3
done
echo "$(date '+%H:%M:%S')  watcher 结束" >> "$LOG"
