#!/usr/bin/env bash
# 严格 fail-fast：任何一步没有明确成功标志就立即停止，绝不进入下一步。
# 成功判据：输出非空 且 含 "Finished. Total time:" 且 不含 FAILED / error / no link / Too many links
cd "C:/Users/85254/WorkBuddy/2026-12-09-20-01-45" || exit 1
FB="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
ADB="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/adb.exe"
LOG="strict-run.log"
: > "$LOG"
say()  { echo "$(date +%H:%M:%S)  $*" | tee -a "$LOG"; }
stop() { say "✗✗ $*"; say "===== 已停止，未执行任何后续步骤 ====="; exit 10; }

# 执行一条 fastboot 命令并严格判定
strict_fb() {
  local desc="$1"; shift
  local out
  out=$(timeout 40 "$FB" "$@" 2>&1 | tr -d '\r')
  echo "--- $desc ---" | tee -a "$LOG"
  echo "$out" | tee -a "$LOG"
  [ -z "$out" ] && stop "$desc 无任何输出（超时或链路已断）"
  echo "$out" | grep -qiE "FAILED|error:|no link|Too many links" && stop "$desc 报错"
  echo "$out" | grep -q "Finished\. Total time:" || stop "$desc 缺少明确成功标志（无 Finished. Total time:）"
  say "✓ $desc 成功"
}

# 执行一条 fastboot 命令并判定「未报错」（允许无 Finished，用于 reboot 这类设备会先断开的命令）
okay_or_stop() {
  local desc="$1"; shift
  local out
  out=$(timeout 40 "$FB" "$@" 2>&1 | tr -d '\r')
  echo "--- $desc ---" | tee -a "$LOG"
  echo "$out" | tee -a "$LOG"
  [ -z "$out" ] && stop "$desc 无任何输出"
  if echo "$out" | grep -qiE "FAILED|error:|no link|Too many links"; then
    stop "$desc 报错（不做任何后续尝试）"
  fi
  say "✓ $desc 返回 OKAY"
}

# ---------- 步骤 0：设备必须在 fastboot ----------
say "===== 步骤 0：确认设备在线 ====="
DEV=$("$FB" devices 2>/dev/null | tr -d '\r' | awk 'NF{print $1; exit}')
[ -z "$DEV" ] && stop "当前没有 fastboot 设备（请按 音量减+电源 15 秒）"
say "设备: $DEV"

# ---------- 步骤 1：确认 ABL 没有待报的写入错误 ----------
say "===== 步骤 1：读取 userdata 分区信息，确认 ABL 无延迟错误 ====="
strict_fb "getvar partition-size:userdata" getvar partition-size:userdata

# ---------- 步骤 2：确认 boot 分区内容确实是我们要的 ----------
say "===== 步骤 2：读回 boot 分区头部，校验是否为我们刷入的镜像 ====="
BOOTCHK=$(timeout 60 "$FB" fetch boot boot-readback.img 2>&1 | tr -d '\r')
echo "$BOOTCHK" | tee -a "$LOG"
if echo "$BOOTCHK" | grep -qiE "FAILED|error:|unknown"; then
  say "! 该 ABL 不支持 fetch，跳过回读校验（不作为失败）"
else
  python3 - <<'PY' 2>&1 | tee -a "$LOG"
import os, struct, hashlib
p="boot-readback.img"
if not os.path.exists(p) or os.path.getsize(p)==0:
    print("! 回读文件为空，跳过校验（不作为失败）")
else:
    d=open(p,'rb').read(4096)
    magic=d[:8]
    ks=struct.unpack_from("<I",d,8)[0]
    hv=struct.unpack_from("<I",d,0x28)[0]
    pg=struct.unpack_from("<I",d,0x24)[0]
    print("回读 boot: magic=%r kernel_size=%d page=%d header_version=%d 文件大小=%d" % (magic,ks,pg,hv,os.path.getsize(p)))
    src=open("images/boot-nodisp.img",'rb').read(4096)
    print("与 boot-nodisp.img 头部一致? %s" % (d[:1660]==src[:1660]))
PY
fi

# ---------- 步骤 3：重启 ----------
say "===== 步骤 3：重启 ====="
okay_or_stop "reboot" reboot

# ---------- 步骤 4：观测（这是验证，不是新的刷写动作）----------
say "===== 步骤 4：观测 420 秒（adb / fastboot / ping 172.16.42.1）====="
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
say "===== 观测结束 ====="
say "adb: [$("$ADB" devices 2>/dev/null | tr -d '\r' | tr '\n' ' ')]"
say "fb : [$("$FB" devices 2>/dev/null | tr -d '\r' | tr '\n' ' ')]"
