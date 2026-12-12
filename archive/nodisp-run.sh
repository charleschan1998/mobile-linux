#!/bin/bash
# ============================================================
# nodisp-run.sh — 一次跑完：刷禁用显示的 boot + 刷 pmOS 根分区 + 重启检测
#   检测通道: ping 172.16.42.1（pmOS RNDIS 网络起来才算成功）
# ============================================================
HERE="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45"
FB="$HERE/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
ADB="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/adb.exe"
LOG="$HERE/nodisp-run.log"
: > "$LOG"
say(){ echo "$(date '+%H:%M:%S')  $*" | tee -a "$LOG"; }
pingok(){ ping -n 1 -w 900 172.16.42.1 >/dev/null 2>&1; }

say "===== 等 fastboot（最长 10 分钟）====="
DEV=""
for i in $(seq 1 600); do
  D=$("$FB" devices 2>/dev/null | awk 'NF && $1!="????????????"{print $1; exit}')
  [ -n "$D" ] && { DEV="$D"; break; }
  [ $((i % 30)) -eq 0 ] && say "t+${i}s 等 fastboot…"
  sleep 1
done
[ -z "$DEV" ] && { say "=== 超时 ==="; exit 10; }
say "fastboot: $DEV  电压=$("$FB" getvar battery-voltage 2>&1|grep -oE '[0-9]{4}'|head -1)mV"

say "===== 1/2 刷 boot（禁用显示的设备树 + BUZZ 心跳）====="
"$FB" flash boot "$HERE/images/boot-nodisp.img" 2>&1 | tr -d '\r' | tail -3 | sed 's/^/  /' | tee -a "$LOG"

say "===== 2/2 刷 userdata（pmOS 根分区，1.4G，耐心）====="
"$FB" flash userdata "$HERE/images/xiaomi-lmi.img" 2>&1 | tr -d '\r' | tail -4 | sed 's/^/  /' | tee -a "$LOG"

say "===== 重启 ====="
"$FB" reboot 2>&1 | tr -d '\r' | sed 's/^/  /' | tee -a "$LOG"
say ">>> 如果这轮成功，手机应震 2 次左右（BUZZ 1 + switch_root）<<<"

say "===== 300 秒检测：adb / fastboot / ping 172.16.42.1 ====="
prev=""; hit=""; first=""
for i in $(seq 1 300); do
  a=$("$ADB" devices 2>/dev/null | awk 'NR>1&&NF{printf "%s ",$1}')
  f=$("$FB" devices 2>/dev/null | awk 'NF{printf "%s ",$1}')
  p=""; pingok && p="PING_OK"
  cur="adb=[${a}] fb=[${f}] ${p}"
  if [ "$cur" != "$prev" ]; then say "t+${i}s  $cur"; prev="$cur"; fi
  [ -n "$a" ] && hit="adb"
  [ -n "$p" ] && hit="ping"
  if [ -z "$first" ] && [ -n "$hit" ]; then first=$i; say "  ★★ 首次探测到: $hit @ t+${i}s"; fi
  [ $((i % 50)) -eq 0 ] && say "t+${i}s  心跳 $( [ -n "$hit" ] && echo "$hit" || echo '三通道全空' )"
  [ -n "$hit" ] && break
  sleep 1
done

say "===== 结论 ====="
if [ -z "$hit" ]; then
  say "NODISP_DEAD —— 禁用显示后 300 秒仍然三通道全空。"
  say "  → 显示子系统不是卡死原因，这个假设排除"
  exit 20
fi
say "NODISP_ALIVE —— 成功了！命中通道: $hit"
say "--- 网络现状 ---"
ipconfig 2>/dev/null | tr -d '\r' | grep -A2 -iE "172\.16\.42|Remote NDIS|RNDIS" | head -20 | tee -a "$LOG"
say "--- 试着直接 ssh（无密码交互会卡，所以只测端口）---"
say "===== 完成 ====="
