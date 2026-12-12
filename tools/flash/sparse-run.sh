#!/usr/bin/env bash
# 用标准 sparse 镜像完整写入 userdata（绕开 fastboot 大小解析 bug）→ 刷 boot → 重启 → 观测
cd "C:/Users/85254/WorkBuddy/2026-12-09-20-01-45" || exit 1
FB="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
ADB="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/adb.exe"
LOG="sparse-run.log"
: > "$LOG"
say() { echo "$(date +%H:%M:%S)  $*" | tee -a "$LOG"; }

say "===== 1/5 等 fastboot（最长 10 分钟，请按 音量减+电源 15 秒）====="
for i in $(seq 1 120); do
  if "$FB" devices 2>/dev/null | grep -q fastboot; then
    say "fastboot: $("$FB" devices 2>/dev/null | tr -d '\r' | awk '{print $1}')  ($("$FB" getvar battery-voltage 2>&1 | tr -d '\r' | grep -o '[0-9]*mV\|[0-9]\+$' | head -1))"
    break
  fi
  [ $((i % 20)) -eq 0 ] && say "  t+$((i*5))s 等 fastboot…"
  sleep 5
done
if ! "$FB" devices 2>/dev/null | grep -q fastboot; then say "✗ 10 分钟没有 fastboot，退出"; exit 2; fi

say "===== 2/5 确认 sparse 镜像合法 ====="
python3 - <<'PY' 2>&1 | tee -a "$LOG"
import struct, os
p="images/xiaomi-lmi.sparse.img"
sz=os.path.getsize(p)
h=open(p,'rb').read(28)
m,maj,mnr,fhs,chs,blk,tb,tc,ck=struct.unpack("<IHHHHIIII",h)
print("  %s  %d 字节 (%.1f MiB)" % (p, sz, sz/1048576))
print("  magic=%08x (需 ed26ff3a)  blk=%d  total_blks=%d  chunks=%d" % (m,blk,tb,tc))
print("  => 逻辑展开后 = %d 字节 (%.1f MiB)" % (tb*blk, tb*blk/1048576))
assert m==0xED26FF3A, "sparse magic 不对"
PY

say "===== 3/5 刷 userdata（sparse，完整 1426 MiB）====="
"$FB" flash userdata images/xiaomi-lmi.sparse.img 2>&1 | tee -a "$LOG" | grep -E "Sending|Writing|FAILED|error|Finished" | tail -8

say "===== 4/5 刷 boot（禁用显示 dtb + BUZZ 心跳）====="
"$FB" flash boot images/boot-nodisp.img 2>&1 | tee -a "$LOG" | grep -E "Sending|Writing|FAILED|Finished" | tail -5

say "===== 5/5 重启并观测 420 秒 ====="
"$FB" reboot 2>&1 | tee -a "$LOG" | tail -2
say ">>> 手机若震 2-4 下 = 内核进了 initramfs；若明显发热 = 内核在跑 <<<"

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
ping -n 1 -w 900 172.16.42.1 >/dev/null 2>&1 && say "ping = OK" || say "ping = 不通"
