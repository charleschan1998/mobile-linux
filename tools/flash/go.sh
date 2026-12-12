#!/bin/bash
# ============================================================================
# go.sh —— lmi 无屏安装：一条命令走完
#
#   bash go.sh --check     只做本地校验 + 看设备在不在，不写任何东西
#   bash go.sh --flash     只刷 boot 并重启，然后等 telnet 起来
#   bash go.sh --install   只做手机端安装（假定 telnet 已通）
#   bash go.sh             全流程：刷 boot -> 重启 -> 等 telnet -> 装根分区 -> 等 22
#
# 只碰 boot 一个分区。绝不 erase，绝不碰 userdata 以外的任何分区。
# userdata 的写入由手机自己 dd 完成（ABL 对大文件 flash 会死，已两次实证）。
# ============================================================================
set -u
set -o pipefail

ROOT="/c/Users/85254/WorkBuddy/2026-12-09-20-01-45"
FB="$ROOT/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
IMG="$ROOT/images/boot-pmos-net.img"
LOG="$ROOT/go.log"
TMP="$ROOT/.go.tmp"

MODE="${1:-all}"
case "$MODE" in
  --check)   MODE=check ;;
  --flash)   MODE=flash ;;
  --install) MODE=install ;;
  "" | all)  MODE=all ;;
  *) echo "未知参数 $MODE"; exit 64 ;;
esac

: > "$LOG"
say(){ echo "$(date +%H:%M:%S)  $*" | tee -a "$LOG" >&2; }   # 走 stderr，避免污染 $(...) 捕获
die(){ say "!!! 中止：$*"; say "!!! 后续步骤一律不执行，设备保持现状"; rm -f "$TMP"; exit 1; }

# ---------- 本地校验 ----------
[ -f "$IMG" ] || die "找不到 $IMG"
SZ=$(stat -c %s "$IMG")
MD5=$(md5sum "$IMG" | awk '{print $1}')
say "镜像 $IMG"
say "  大小=$SZ  md5=$MD5"
[ "$SZ" -eq 52957184 ] || die "镜像大小不是预期的 52957184"
[ "$MD5" = "e891ff3d6cdf3cab13bcc83625ecdedc" ] || die "镜像 md5 与构建产物不一致，拒绝刷入"
python3 - "$IMG" <<'PY' || die "镜像结构自检失败"
import sys, struct, gzip
d = open(sys.argv[1], 'rb').read()
assert d[:8] == b'ANDROID!', "magic"
pg = struct.unpack_from("<I", d, 36)[0]
ks = struct.unpack_from("<I", d, 8)[0]
rs = struct.unpack_from("<I", d, 16)[0]
hv = struct.unpack_from("<I", d, 40)[0]
hs = struct.unpack_from("<I", d, 0x66C)[0]
assert (pg, hv, hs) == (4096, 2, 1660), f"page/hv/hsize={pg}/{hv}/{hs}"
ro = pg + ((ks + pg - 1)//pg)*pg
assert d[ro:ro+2] == b'\x1f\x8b', "ramdisk 不是 gzip"
rd = gzip.decompress(d[ro:ro+rs])
assert rd.count(b'BUZZ') == 4, "BUZZ != 4"
assert b'hooks/50-lmi-net-shell.sh' in rd, "hook 不在 ramdisk 里"
assert b'telnetd -b 172.16.42.1:23' in rd, "hook 缺 telnetd"
assert b'deviceinfo_no_framebuffer' in rd, "缺 no_framebuffer"
cmd = d[0x40:0x240].split(b'\0')[0]
assert b'pmos_root_uuid=' in cmd and b'console=ttyMSM0' in cmd, "cmdline 缺项"
print("    结构自检 OK: gzip ramdisk / BUZZ=4 / hook 就位 / no_framebuffer / cmdline 完整")
PY

# ---------- fastboot 严格执行（输出直接落文件，避免管道缓冲看不见进度）----------
fb_run(){
  local tmo="$1"; shift
  local desc="$1"; shift
  say "--- $desc  (fastboot $*)"
  : > "$TMP"
  timeout "$tmo" "$FB" "$@" > "$TMP" 2>&1
  local rc=$?
  sed 's/\r$//' "$TMP" | sed 's/^/    | /' | tee -a "$LOG"
  local out; out=$(sed 's/\r$//' "$TMP")
  [ -z "$out" ] && die "$desc：输出为空（rc=$rc，可能超时）"
  if printf '%s' "$out" | grep -qiE 'FAILED|error|no link|Invalid|not found|unknown command'; then
    die "$desc：$(printf '%s' "$out" | head -2 | tr '\n' ' ')"
  fi
  printf '%s' "$out" | grep -q "Finished. Total time" || die "$desc：缺少 Finished 标记（rc=$rc）"
  say "    -> 成功"
}

wait_fastboot(){
  local limit="${1:-300}" i
  say "===== 等待 fastboot 设备（最长 ${limit}s）====="
  for i in $(seq 1 "$limit"); do
    if "$FB" devices 2>/dev/null | tr -d '\r' | grep -q "fastboot"; then
      say "    发现: $("$FB" devices 2>/dev/null | tr -d '\r' | awk 'NF{print $1; exit}')  (t+${i}s)"
      return 0
    fi
    [ $((i % 20)) -eq 0 ] && say "    t+${i}s 仍在等待…"
    sleep 1
  done
  die "等待 ${limit}s 仍无 fastboot 设备"
}

barrier(){
  local tag="$1" ok=0 i out
  say "===== 通道屏障[$tag]：连续 3 次 getvar 正常 ====="
  for i in $(seq 1 20); do
    out=$(timeout 12 "$FB" getvar partition-size:boot 2>&1 | tr -d '\r')
    if printf '%s' "$out" | grep -q "partition-size:boot" && \
       ! printf '%s' "$out" | grep -qiE 'FAILED|no link'; then
      ok=$((ok+1)); say "    第${i}次 正常 ($ok/3)"
      [ "$ok" -ge 3 ] && { say "    -> 通道稳定"; return 0; }
    else
      ok=0; say "    第${i}次 无响应，计数清零"
    fi
    sleep 4
  done
  die "通道屏障[$tag] 未通过（拔插数据线重试最有效）"
}

wait_telnet(){
  local limit="${1:-180}" i
  say "===== 等待手机 telnetd（172.16.42.1:23，最长 ${limit}s）====="
  for i in $(seq 1 "$limit"); do
    if python3 -c "import socket,sys
try:
    s=socket.create_connection(('172.16.42.1',23),timeout=1.5); s.close(); sys.exit(0)
except Exception: sys.exit(1)" 2>/dev/null; then
      say "    telnet 已就绪 (t+${i}s)"
      return 0
    fi
    [ $((i % 15)) -eq 0 ] && say "    t+${i}s 还没起来（手机会震动 3 下表示 hook 已执行）"
    sleep 1
  done
  return 1
}

say "########## go.sh 模式=$MODE ##########"

if [ "$MODE" = "check" ]; then
  say "===== --check：本地校验完成，未接触设备 ====="
  "$FB" devices 2>&1 | sed 's/^/    fastboot: /' | tee -a "$LOG"
  rm -f "$TMP"; exit 0
fi

if [ "$MODE" = "install" ]; then
  say "===== 跳过刷写，直接安装 ====="
  python3 "$ROOT/lmi-install.py" 2>&1 | tee -a "$LOG"
  exit ${PIPESTATUS[0]}
fi

wait_fastboot 300

# ---------- 序列号门禁：??????? 说明 USB 描述符都读不出来，后面全部没意义 ----------
sn_gate(){
  local i sn
  say "===== 序列号门禁 ====="
  for i in 1 2 3; do
    sn=$("$FB" devices 2>/dev/null | tr -d '\r' | awk 'NF{print $1; exit}')
    say "    第${i}次 = ${sn:-（空）}"
    case "${sn:-}" in
      ""|"????????????") sleep 3 ;;
      *) return 0 ;;
    esac
  done
  say "!!! 序列号读不到（$sn）。这是 USB 链路已损坏的确定信号。"
  say "!!! 此时任何写入都会把端点拖死（AdbWriteEndpointSync 121）。"
  say "!!! 处理：长按电源 15s 断电 -> 拔插数据线（换口/换线）-> 重新进 fastboot"
  die "序列号门禁未通过"
}
sn_gate

say "===== 设备核对 ====="
# 老版 fastboot(31.0.3) 刚拿到设备时偶发读不到变量，重试到拿到为止
getvar_val(){
  local name="$1" pat="$2" i out v
  for i in $(seq 1 3); do
    out=$(timeout 15 "$FB" getvar "$name" 2>&1 | tr -d '\r')
    v=$(printf '%s' "$out" | grep -oE "$pat" | head -1)
    if [ -n "${v:-}" ]; then printf '%s' "$v"; return 0; fi
    say "    读 $name 第${i}次为空，重试…"
    sleep 2
  done
  return 1
}
P=$(getvar_val product 'product: *[A-Za-z0-9_]+' | sed 's/.*: *//') || P=""
say "    product = ${P:-（读不到）}"
[ "${P:-}" = "lmi" ] || die "product 不是 lmi，停止"
BS=$(getvar_val partition-size:boot '0x[0-9a-fA-F]+') || BS=""
say "    boot 分区 = ${BS:-（读不到）}"
[ "${BS:-}" = "0x8000000" ] || die "boot 分区大小异常（期望 0x8000000）"

# ---------- 写入前链路健康门禁（只读，绝不写设备）----------
# 今晚三次失败的共同前兆：getvar 时快时慢 / fastboot devices 序列号变成 ????????
# 只要出现这些信号，任何写入都会把 USB 批量端点拖死（AdbWriteEndpointSync 121）。
# 所以：链路不健康就不许写。
link_health(){
  local i sn t0 t1 dt out ok=0 bad=0
  say "===== 写入前链路门禁（只读，5 次 getvar + 序列号核对）====="

  # 1) 序列号必须能读到（???????????? 表示描述符读取已经失败）
  for i in 1 2 3; do
    sn=$("$FB" devices 2>/dev/null | tr -d '\r' | awk 'NF{print $1; exit}')
    say "    序列号第${i}次 = ${sn:-（空）}"
    case "${sn:-}" in
      ""|"????????????") sleep 2 ;;
      *) break ;;
    esac
  done
  case "${sn:-}" in
    ""|"????????????") die "序列号读不到（$sn），USB 链路已损坏，禁止写入" ;;
  esac

  # 2) 连续 5 次 getvar，每次必须 <4s 且返回 lmi
  for i in 1 2 3 4 5; do
    t0=$(date +%s%N)
    out=$(timeout 15 "$FB" getvar product 2>&1 | tr -d '\r')
    t1=$(date +%s%N); dt=$(( (t1 - t0) / 1000000 ))
    if printf '%s' "$out" | grep -q "product: *lmi" && ! printf '%s' "$out" | grep -qiE 'FAILED|121'; then
      if [ "$dt" -le 4000 ]; then
        ok=$((ok+1)); say "    getvar 第${i}次 OK  ${dt}ms  ($ok/5)"
      else
        bad=$((bad+1)); say "    getvar 第${i}次 太慢 ${dt}ms —— 链路已劣化"
      fi
    else
      bad=$((bad+1)); say "    getvar 第${i}次 失败 ${dt}ms：$(printf '%s' "$out" | head -1)"
    fi
    sleep 1
  done
  [ "$ok" -eq 5 ] && [ "$bad" -eq 0 ] || die "链路门禁未通过（成功 $ok/5，异常 $bad 次）——此时写入必然拖死端点，已拒绝"
  say "    -> 链路健康，允许写入"
}

link_health

say "===== 刷 boot ====="
fb_run 400 "flash boot" flash boot "$IMG"
say "===== 静置 30 秒（ABL 异步写盘）====="
for i in 1 2 3; do sleep 10; say "    已静置 $((i*10))s / 30s"; done
barrier "写 boot 后"

say "===== 重启 ====="
fb_run 60 "reboot" reboot

say "===== 观测 ====="
if wait_telnet 180; then
  say "手机已经跑起 initramfs 并开了 telnetd。开始装根分区。"
  python3 "$ROOT/lmi-install.py" 2>&1 | tee -a "$LOG"
  RC=${PIPESTATUS[0]}
  say "lmi-install.py 退出码 $RC"
  rm -f "$TMP"; exit "$RC"
else
  say "!!! 180s 内 telnet 没起来"
  say "!!! 说明 initramfs 没跑到 hook。可能原因（按概率）："
  say "!!!   a) 内核没起来（dtb/cmdline）"
  say "!!!   b) USB gadget 没枚举（看设备管理器有没有 RNDIS/串口设备）"
  say "!!!   c) Windows 没拿到 172.16.42.x（看 ipconfig）"
  say "!!! 现在只读诊断："
  "$FB" devices 2>&1 | sed 's/^/    fastboot: /' | tee -a "$LOG"
  ipconfig 2>/dev/null | grep -B2 -A2 "172\.16\.42" | tee -a "$LOG"
  rm -f "$TMP"; exit 2
fi
