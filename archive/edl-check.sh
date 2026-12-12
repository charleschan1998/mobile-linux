#!/bin/bash
# ============================================================
# edl-check.sh — 最后一张牌：尝试进 EDL/9008
#   EDL 跑在 XBL/PBL，不依赖内核，是软砖的唯一翻盘路径
# ============================================================
HERE="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45"
FB="$HERE/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
ADB="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/adb.exe"
LOG="$HERE/edl-check.log"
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
[ -z "$DEV" ] && { say "=== 超时：没等到 fastboot ==="; exit 10; }
say "fastboot: $DEV（fastboot 通道确认可用）"

say "===== 顺便把上次没刷成功的 recovery 补上 ====="
if "$FB" flash recovery "$HERE/backup/recovery-original.img" 2>&1 | tr -d '\r' | tee -a "$LOG" | grep -q "OKAY"; then
  say "recovery 还原成功"
else
  say "recovery 仍然刷写失败（不影响 EDL 尝试）"
fi

say "===== oem device-info ====="
"$FB" oem device-info 2>&1 | tr -d '\r' | sed 's/^/  /' | tee -a "$LOG"

say "===== 尝试进 EDL ====="
for cmd in "oem edl" "oem enter-edl" "oem reboot-edl" "reboot-edl"; do
  out=$("$FB" $cmd 2>&1 | tr -d '\r' | tr '\n' ' ')
  say "  fastboot $cmd  ->  ${out:-(无输出)}"
  echo "$out" | grep -qi "OKAY\|success\|reboot" && { say "  ★ 该命令被接受"; break; }
  sleep 1
done

say "===== 等待 20 秒让设备复位进 EDL ====="
sleep 20
say "adb=[$("$ADB" devices 2>/dev/null | awk 'NR>1&&NF{printf "%s ",$1}')]  fastboot=[$("$FB" devices 2>/dev/null | awk 'NF{printf "%s ",$1}')]"
say "===== 完成。下一步用设备管理器确认是否出现 9008 ====="
