#!/bin/bash
# ============================================================
# power-test.sh — 检验设备能否挺过一次「复位」
#   fastboot reboot-bootloader 全程不涉及内核
#   能回到 fastboot  => 复位/重枚举链路正常，问题在 kernel
#   回不来            => 复位即断电 => 供电问题（电池/VBUS）
# ============================================================
HERE="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45"
FB="$HERE/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
LOG="$HERE/power-test.log"
: > "$LOG"
say(){ echo "$(date '+%H:%M:%S')  $*" | tee -a "$LOG"; }

say "===== 等 fastboot（最长 10 分钟）====="
for i in $(seq 1 600); do
  D=$("$FB" devices 2>/dev/null | awk 'NF && $1!="????????????"{print $1; exit}')
  [ -n "$D" ] && { DEV="$D"; break; }
  [ $((i % 30)) -eq 0 ] && say "t+${i}s 等 fastboot…"
  sleep 1
done
[ -z "$DEV" ] && { say "=== 超时 ==="; exit 10; }
say "fastboot: $DEV"

say "===== 连读 8 次电池电压（看是否在抖动/是否像 VBUS）====="
for i in $(seq 1 8); do
  v=$("$FB" getvar battery-voltage 2>&1 | tr -d '\r' | grep -oE '[0-9]{4}' | head -1)
  say "  第 $i 次: ${v} mV"
  sleep 1
done
say "  参考: 满电锂电约 4200-4350mV；持续 >=4400mV 且几乎不跳 -> 更像 VBUS"

say "===== 关键测试: fastboot reboot-bootloader ====="
"$FB" reboot-bootloader 2>&1 | tr -d '\r' | sed 's/^/  /' | tee -a "$LOG"

say "===== 90 秒观察是否回到 fastboot ====="
back=""
for i in $(seq 1 90); do
  D=$("$FB" devices 2>/dev/null | awk 'NF && $1!="????????????"{print $1; exit}')
  if [ -n "$D" ]; then back=$i; say "  ★ t+${i}s 设备回来了: $D"; break; fi
  [ $((i % 15)) -eq 0 ] && say "  t+${i}s  尚未出现"
  sleep 1
done

say "===== 结论 ====="
if [ -n "$back" ]; then
  say "RESET_OK —— 设备在 ${back} 秒后重新枚举为 fastboot。"
  say "  => 复位、掉电恢复、USB 重枚举全部正常。"
  say "  => '重启后消失' 不是供电问题，问题锁定在 kernel/boot 交接阶段。"
  exit 0
else
  say "RESET_DEAD —— reboot-bootloader 后 90 秒设备没有回来。"
  say "  => 设备连一次复位都挺不过，强烈指向供电（电池未供电 / 仅靠 VBUS）"
  exit 21
fi
