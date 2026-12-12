#!/bin/bash
# 只读观测器：等设备上电后是否出现 pmOS 的 USB 网络 / SSH / fastboot
# 不写入设备，不发任何 fastboot 命令（除 devices 查询）
set -u
ROOT="/c/Users/85254/WorkBuddy/2026-12-09-20-01-45"
FB="/c/Users/85254/WorkBuddy/2026-12-09-20-01-45/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
ADB="/c/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/adb.exe"
LOG="$ROOT/watch-boot.log"
LIMIT="${1:-240}"
: > "$LOG"
say(){ echo "$(date +%H:%M:%S)  $*" | tee -a "$LOG"; }

say "===== 观测开始（最长 ${LIMIT}s，纯只读）====="
prev=""
hit="none"
for i in $(seq 1 "$LIMIT"); do
  ipn=$(ipconfig 2>/dev/null | grep -c "172\.16\.42\." || true)
  pg=0; ping -n 1 -w 800 172.16.42.1 >/dev/null 2>&1 && pg=1
  ssh=0
  (exec 3<>/dev/tcp/172.16.42.1/22) >/dev/null 2>&1 && { ssh=1; exec 3<&- 3>&-; }
  fb=$("$FB" devices 2>/dev/null | tr -d '\r' | awk 'NF{printf "%s ",$1}')
  ad=$("$ADB" devices 2>/dev/null | tr -d '\r' | awk 'NR>1&&NF{printf "%s(%s) ",$1,$2}')
  cur="ip172=$ipn ping=$pg ssh22=$ssh fb=[$fb] adb=[$ad]"
  if [ "$cur" != "$prev" ]; then say "t+${i}s  $cur"; prev="$cur"; fi
  [ "$ssh" = "1" ] && { hit="ssh"; break; }
  [ "$pg" = "1" ]  && hit="ping"
  [ $((i % 20)) -eq 0 ] && say "t+${i}s  心跳（当前最好状态=$hit）"
  sleep 1
done

say "===== 观测结束：最好状态 = $hit ====="
if [ "$hit" = "ssh" ]; then
  say "结论：SSH 端口 22 已开放 → pmOS 起来了，userdata 是好的"
elif [ "$hit" = "ping" ]; then
  say "结论：网络通但 22 未开 → initramfs 起来了，根分区可能没挂上"
else
  say "结论：240s 内没有任何 USB 网络迹象 → 设备未进 pmOS（黑屏无响应属预期）"
fi
