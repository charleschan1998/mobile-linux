#!/usr/bin/env bash
# 刷 sparse userdata（带延迟错误检测）+ 刷 boot + 重启 + 观测
cd "C:/Users/85254/WorkBuddy/2026-12-09-20-01-45" || exit 1
FB="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
ADB="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/adb.exe"
LOG="sparse-run2.log"
: > "$LOG"
say() { echo "$(date +%H:%M:%S)  $*" | tee -a "$LOG"; }

wait_fb() {
  for i in $(seq 1 120); do
    if "$FB" devices 2>/dev/null | grep -q fastboot; then
      say "fastboot: $("$FB" devices 2>/dev/null | tr -d '\r' | awk '{print $1}')"
      return 0
    fi
    [ $((i % 20)) -eq 0 ] && say "  t+$((i*5))s 等 fastboot…"
    sleep 5
  done
  return 1
}

say "===== 1/5 等 fastboot（最长 10 分钟）====="
wait_fb || { say "✗ 没有 fastboot，退出"; exit 2; }

# 先刷 boot（小，快），避免被 userdata 的延迟错误连累
say "===== 2/5 刷 boot ====="
"$FB" flash boot images/boot-nodisp.img 2>&1 | tee -a "$LOG" | grep -E "Sending|Writing|FAILED|Finished" | tail -4

# 刷 userdata（fill 版 sparse，678.9 MiB 物理）
say "===== 3/5 刷 sparse userdata（fill 版，物理 678.9 MiB / 逻辑 1426 MiB）====="
"$FB" flash userdata images/xiaomi-lmi.sparse.img 2>&1 | tee -a "$LOG" | grep -E "Sending|Writing|FAILED|Finished" | tail -6

# 关键：用一条无害命令捕获 ABL 的延迟写入错误
say "===== 延迟错误检测（发 getvar，看是否报 Last flash failed）====="
PROBE=$("$FB" getvar partition-size:userdata 2>&1 | tr -d '\r')
echo "$PROBE" | tee -a "$LOG"
if echo "$PROBE" | grep -qi "Last flash failed\|Invalid Parameter"; then
  say "✗ ABL 仍报告 sparse 写入失败，改用纯 raw chunk 版本重刷"
  say "===== 3b/5 刷纯 raw sparse userdata（1426 MiB，较慢）====="
  "$FB" flash userdata images/xiaomi-lmi.rawsparse.img 2>&1 | tee -a "$LOG" | grep -E "Sending|Writing|FAILED|Finished" | tail -6
  PROBE2=$("$FB" getvar partition-size:userdata 2>&1 | tr -d '\r')
  echo "$PROBE2" | tee -a "$LOG"
  if echo "$PROBE2" | grep -qi "Last flash failed\|Invalid Parameter"; then
    say "✗✗ 纯 raw 也被拒，停止重启（避免又一轮空测）"
    exit 3
  fi
  say "✓ 纯 raw 版本通过延迟错误检测"
else
  say "✓ sparse 写入通过延迟错误检测"
fi

say "===== 4/5 重启 ====="
"$FB" reboot 2>&1 | tee -a "$LOG" | tail -2
say ">>> 若震 2-4 下 = 内核进 initramfs；若 5 分钟后明显发热 = 内核在跑 <<<"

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
