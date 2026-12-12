#!/bin/bash
# ============================================================
# probe.sh — 一次跑完的诊断阶梯
#   Step A: 在 fastboot 里读电量/电压/温度，判断是否电量过低
#   Step B: 重启进 Android(MIUI)，180 秒内盯 USB 是否枚举
# 用法: bash probe.sh
# ============================================================
HERE="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45"
FB="$HERE/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
FB2="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/fastboot.exe"
ADB="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/adb.exe"
LOG="$HERE/probe.log"
: > "$LOG"
ts(){ date "+%H:%M:%S"; }
say(){ echo "$(ts)  $*" | tee -a "$LOG"; }

say "===== STEP A: fastboot 自检 ====="
DEV=$("$FB" devices 2>/dev/null | awk 'NF{print $1; exit}')
if [ -z "$DEV" ]; then
  DEV=$("$FB2" devices 2>/dev/null | awk 'NF{print $1; exit}')
  [ -n "$DEV" ] && FB="$FB2"
fi
if [ -z "$DEV" ]; then
  say "结果: NO_FASTBOOT —— 设备没进 fastboot，或 USB 没枚举"
  say "→ 需要先解决物理连接/电量问题"
  exit 10
fi
say "fastboot 设备: $DEV"

for v in battery-voltage battery-soc battery-current battery-temp battery-status \
         product variant current-slot secure hw-revision; do
  out=$("$FB" getvar "$v" 2>&1 | tr -d '\r' | grep -v "^$" | head -2 | sed 's/^[[:space:]]*//' | tr '\n' ' ')
  say "  $v = ${out:-(不支持)}"
done

say "--- 若 battery-voltage 低于 ~3700mV 或 battery-soc 很低，就是电量不足，先充电再谈启动 ---"

say "===== STEP B: 重启进 Android，180 秒盯 USB 枚举 ====="
"$FB" reboot 2>&1 | tr -d '\r' | sed 's/^/  /' | tee -a "$LOG"
say "已发送 reboot，开始轮询（每秒 1 次，共 180 次）"

prev=""
hit=""
for i in $(seq 1 180); do
  a=$("$ADB" devices 2>/dev/null | awk 'NR>1 && NF {print $1" "$2}' | tr '\n' ';')
  f=$("$FB" devices 2>/dev/null | awk 'NF{print $1}' | tr '\n' ';')
  cur="adb=[$a] fb=[$f]"
  if [ "$cur" != "$prev" ]; then
    say "t+${i}s  $cur"
    prev="$cur"
    [ -n "$a$f" ] && hit=1
  fi
  # 每 20 秒打一次心跳，方便确认没卡死
  [ $((i % 20)) -eq 0 ] && say "t+${i}s  心跳 $( [ -n "$hit" ] && echo '已枚举' || echo '仍无设备' )"
  [ -n "$hit" ] && [ $((i % 5)) -eq 0 ] && break
  sleep 1
done

say "===== 结论 ====="
if [ -n "$hit" ]; then
  say "ENUM_OK —— 这台机器能正常启动内核并枚举 USB。"
  say "  → 问题在 pmOS 镜像本身（内核/dtb/initramfs），需要换思路"
else
  say "ENUM_NONE —— 180 秒内 Android 也没枚举。"
  say "  → 不是 pmOS 的问题：电量、USB 口、或 boot 分区状态有问题"
fi
