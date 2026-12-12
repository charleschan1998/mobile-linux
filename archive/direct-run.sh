#!/usr/bin/env bash
# 直连主板端口后的完整刷写：boot -> sparse userdata -> 延迟错误检测 -> reboot -> 观测
cd "C:/Users/85254/WorkBuddy/2026-12-09-20-01-45" || exit 1
FB="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
ADB="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/adb.exe"
LOG="direct-run.log"
: > "$LOG"
say() { echo "$(date +%H:%M:%S)  $*" | tee -a "$LOG"; }
fbp() { timeout 25 "$@" 2>&1 | tr -d '\r'; }

if ! "$FB" devices 2>/dev/null | grep -q fastboot; then
  say "✗ 当前没有 fastboot，退出（请按 音量减+电源 15 秒）"; exit 2
fi
say "fastboot: $("$FB" devices 2>/dev/null | tr -d '\r' | awk '{print $1}')"

say "===== 1/5 刷 boot（禁用显示 dtb + BUZZ 心跳）====="
fbp "$FB" flash boot images/boot-nodisp.img | grep -E "Sending|Writing|FAILED|Finished" | tee -a "$LOG"

say "===== 2/5 刷 sparse userdata（fill 版：物理 678.9 MiB / 逻辑 1426 MiB）====="
fbp "$FB" flash userdata images/xiaomi-lmi.sparse.img | grep -E "Sending|Writing|FAILED|Finished" | tee -a "$LOG"

say "===== 3/5 延迟错误检测 ====="
PROBE=$(fbp "$FB" getvar partition-size:userdata)
echo "$PROBE" | tee -a "$LOG"
if echo "$PROBE" | grep -qi "Last flash failed\|Invalid Parameter"; then
  say "✗ sparse 被判非法，改用纯 raw chunk 版（1426 MiB）"
  say "===== 3b/5 纯 raw sparse ====="
  fbp "$FB" flash userdata images/xiaomi-lmi.rawsparse.img | grep -E "Sending|Writing|FAILED|Finished" | tee -a "$LOG"
  PROBE2=$(fbp "$FB" getvar partition-size:userdata)
  echo "$PROBE2" | tee -a "$LOG"
  echo "$PROBE2" | grep -qi "Last flash failed\|Invalid Parameter" && { say "✗✗ 纯 raw 也被拒，停止"; exit 3; }
  say "✓ 纯 raw 通过"
else
  say "✓ sparse 写入通过延迟错误检测"
fi

say "===== 4/5 重启 ====="
fbp "$FB" reboot | tail -2 | tee -a "$LOG"
say ">>> 若震 2-4 下 = 内核进 initramfs；若 5 分钟后背面明显温热 = 内核在跑 <<<"

say "===== 5/5 观测 420 秒 ====="
prev=""
for i in $(seq 1 140); do
  a=$("$ADB" devices 2>/dev/null | awk 'NR>1&&NF{printf "%s(%s)",$1,$2}')
  f=$("$FB" devices 2>/dev/null | awk 'NF{printf "%s",$1}')
  ping -n 1 -w 700 172.16.42.1 >/dev/null 2>&1 && p="UP" || p=""
  cur="adb=[${a}] fb=[${f}] ping=[${p}]"
  if [ "$cur" != "$prev" ]; then say "t+$((i*3))s $cur"; prev="$cur"; fi
  [ $((i % 20)) -eq 0 ] && say "t+$((i*3))s 心跳 ${cur}"
  [ -n "$a" ] && { say "★★★ ADB 通了 ★★★"; break; }
  [ "$p" = "UP" ] && { say "★★★ PING 通了 ★★★"; break; }
  sleep 3
done
say "===== 结束 ====="
say "adb: [$("$ADB" devices 2>/dev/null | tr -d '\r' | tr '\n' ' ')]"
say "fb : [$("$FB" devices 2>/dev/null | tr -d '\r' | tr '\n' ' ')]"
