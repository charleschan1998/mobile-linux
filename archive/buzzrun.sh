#!/usr/bin/env bash
# 唯一未测组合：原始 dtb 的 boot-buzz.img + 真实 flash + 40 秒判定
cd "C:/Users/85254/WorkBuddy/2026-12-09-20-01-45" || exit 1
FB="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
PS="/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
LOG="buzzrun.log"
: > "$LOG"
say()  { echo "$(date +%H:%M:%S)  $*" | tee -a "$LOG"; }
stop() { say "✗✗ $*"; say "===== 已停止 ====="; exit 10; }

say "===== 步骤0 设备 ====="
DEV=$("$FB" devices 2>/dev/null | tr -d '\r' | awk 'NF{print $1; exit}')
[ -z "$DEV" ] && stop "没有 fastboot 设备"
say "设备: $DEV"

say "===== 步骤1 刷 boot-buzz.img（原始 dtb，仅 BUZZ 心跳）====="
ok=0
for try in 1 2; do
  OUT=$(timeout 60 "$FB" flash boot images/boot-buzz.img 2>&1 | tr -d '\r')
  echo "$OUT" | tee -a "$LOG"
  if echo "$OUT" | grep -q "Finished\. Total time:" && ! echo "$OUT" | grep -qiE "FAILED|error:"; then
    okay=1
  else
    if echo "$OUT" | grep -q "Finished\. Total time:"; then
      say "! 第 $try 次返回 Finished 但含 FAILED 关键字，视为失败"
    else
      say "! 第 $try 次无明确完成标志"
    fi
    [ $try -eq 2 ] && stop "刷 boot 两次都失败，不再继续"
    say "  重试同一步…"; sleep 3
  fi
done
[ "${okay:-0}" != "1" ] && stop "刷 boot 未成功"
say "✓ boot 刷写成功"

say "===== 步骤2 reboot ====="
R=$(timeout 40 "$FB" reboot 2>&1 | tr -d '\r')
echo "$R" | tee -a "$LOG"
echo "$R" | grep -qiE "FAILED|error:|no link" && stop "reboot 报错，不进入观测"
say "✓ reboot OKAY"

say "===== 步骤3 只等 40 秒（判据：任何手机 VID 出现在 PnP）====="
for i in $(seq 1 8); do
  sleep 4
  p=$("$PS" -NoProfile -Command "(Get-PnpDevice -PresentOnly | ? { \$_.InstanceId -match 'VID_18D1|VID_2717|VID_05C6|VID_0525' } | % { \$_.InstanceId.Split('\\')[-1] }) -join ','" 2>/dev/null | tr -d '\r')
  fb=$("$FB" devices 2>/dev/null | tr -d '\r' | awk 'NF{print $1; exit}')
  if [ -n "$p" ] || [ -n "$fb" ]; then
    say "t+$((i*4))s ★ 检测到设备: PnP=[$p] fb=[$fb]"
    say "★★★ 内核起来了 ★★★"
    break
  fi
  [ "$i" = "8" ] && say "t+32s 仍无任何手机设备"
  sleep 0
done

say "===== 结论 ====="
p=$("$PS" -NoProfile -Command "(Get-PnpDevice -PresentOnly | ? { \$_.InstanceId -match 'VID_18D1|VID_2717|VID_05C6|VID_0525' } | % { \$_.InstanceId.Split('\\')[-1] }) -join ','" 2>/dev/null | tr -d '\r')
fb=$("$FB" devices 2>/dev/null | tr -d '\r' | awk 'NF{print $1; exit}')
if [ -z "$p" ] && [ -z "$fb" ]; then
  say "40 秒内零枚举 → 这个组合也起不来"
else
  say "有枚举: PnP=[$p] fb=[$fb]"
fi
