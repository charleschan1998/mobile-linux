#!/bin/bash
# ============================================================================
# safe-run.sh —— 刷「安全版」镜像并等通道起来
#
#   bash safe-run.sh --check     只读：校验镜像 + 看设备在不在，不碰设备
#   bash safe-run.sh             刷 boot-safe.img -> 重启 -> 等 telnet/ssh
#   bash safe-run.sh --restore   刷回 Android 原厂 boot（万一要救砖）
#
# 只碰 boot 分区，绝不 erase，绝不碰 userdata。
# 写入前有两道只读门禁：序列号门禁 + 链路健康门禁（5 次 getvar 全部 <4s）。
# 这两道门禁是今晚三次 AdbWriteEndpointSync 121 之后加的，别拆。
# ============================================================================
set -u
set -o pipefail

ROOT="/c/Users/85254/WorkBuddy/2026-12-09-20-01-45"
FB="$ROOT/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
IMG="$ROOT/images/boot-safe.img"
ORIG="$ROOT/backup/boot-android-original.img"
LOG="$ROOT/safe-run.log"
TMP="$ROOT/.safe.tmp"

MODE="run"
case "${1:-}" in
  --check)   MODE=check ;;
  --restore) MODE=restore ;;
  ""|--run)  MODE=run ;;
  *) echo "未知参数 $1"; exit 64 ;;
esac

: > "$LOG"
say(){ echo "$(date +%H:%M:%S)  $*" | tee -a "$LOG" >&2; }
die(){ say "!!! 中止：$*"; say "!!! 后续步骤一律不执行，设备保持现状"; rm -f "$TMP"; exit 1; }

# ============================================================ 本地校验
check_image(){
  local img="$1" want_md5="$2" want_sz="$3"
  [ -f "$img" ] || die "找不到 $img"
  local sz md5
  sz=$(stat -c %s "$img"); md5=$(md5sum "$img" | awk '{print $1}')
  say "镜像 $(basename "$img")"
  say "  大小=$sz  md5=$md5"
  [ "$sz" = "$want_sz" ] || die "大小不是预期的 $want_sz"
  [ "$md5" = "$want_md5" ] || die "md5 与构建产物不一致，拒绝刷入"
  python3 - "$img" <<'PY' || die "镜像结构自检失败"
import sys, struct, gzip
d = open(sys.argv[1], 'rb').read()
assert d[:8] == b'ANDROID!', "magic 错"
pg = struct.unpack_from("<I", d, 36)[0]
ks = struct.unpack_from("<I", d, 8)[0]
rs = struct.unpack_from("<I", d, 16)[0]
hv = struct.unpack_from("<I", d, 40)[0]
hs = struct.unpack_from("<I", d, 0x66C)[0]
ds = struct.unpack_from("<I", d, 0x670)[0]
assert (pg, hv, hs) == (4096, 2, 1660), f"page/hv/hsize={pg}/{hv}/{hs}"
ro = pg + ((ks + pg - 1)//pg)*pg
assert d[ro:ro+2] == b'\x1f\x8b', "ramdisk 不是 gzip（4.19 内核只认 gzip）"
rd = gzip.decompress(d[ro:ro+rs])
assert b'safe init start' in rd, "ramdisk 里不是安全版 init"
assert b'functions/rndis.usb0' in rd, "缺 rndis"
assert b'functions/acm.GS0' in rd, "缺 acm"
assert b'lmi-go-switch' in rd, "缺逃生门"
cmd = d[0x40:0x240].split(b'\0')[0]
assert b'console=ttyMSM0' in cmd, "cmdline 缺 console"
print("    结构自检 OK: gzip ramdisk / 安全版 init / rndis+acm / 逃生门 / cmdline 完整")
PY
}

# ============================================================ fastboot 执行
fb_run(){
  local tmo="$1" desc="$2"; shift 2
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
    [ $((i % 20)) -eq 0 ] && say "    t+${i}s 仍在等待…（手机需处于 fastboot：关机后音量减+电源）"
    sleep 1
  done
  die "等待 ${limit}s 仍无 fastboot 设备"
}

# ============================================================ 只读门禁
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
  say "!!! 序列号读不到（$sn）—— USB 链路已损坏的确定信号"
  say "!!! 此时写入必然把端点拖死（AdbWriteEndpointSync 121）"
  say "!!! 处理：长按电源 15s 断电 -> 换口换线 -> 重新进 fastboot"
  die "序列号门禁未通过"
}

getvar_val(){
  local name="$1" pat="$2" i out v
  for i in 1 2 3; do
    out=$(timeout 15 "$FB" getvar "$name" 2>&1 | tr -d '\r')
    v=$(printf '%s' "$out" | grep -oE "$pat" | head -1)
    [ -n "${v:-}" ] && { printf '%s' "$v"; return 0; }
    say "    读 $name 第${i}次为空，重试…"
    sleep 2
  done
  return 1
}

link_health(){
  local i sn t0 t1 dt out ok=0 bad=0
  say "===== 写入前链路门禁（只读，5 次 getvar + 序列号核对）====="
  for i in 1 2 3; do
    sn=$("$FB" devices 2>/dev/null | tr -d '\r' | awk 'NF{print $1; exit}')
    say "    序列号第${i}次 = ${sn:-（空）}"
    case "${sn:-}" in ""|"????????????") sleep 2 ;; *) break ;; esac
  done
  case "${sn:-}" in ""|"????????????") die "序列号读不到（$sn），USB 链路已损坏，禁止写入" ;; esac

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
  [ "$ok" -eq 5 ] && [ "$bad" -eq 0 ] || die "链路门禁未通过（成功 $ok/5，异常 $bad 次）—— 写入会拖死端点，已拒绝"
  say "    -> 链路健康，允许写入"
}

# ============================================================ 等通道
port_open(){
  python3 -c "
import socket,sys
try:
    s=socket.create_connection(('172.16.42.1',$1),timeout=1.5); s.close(); sys.exit(0)
except Exception: sys.exit(1)" 2>/dev/null
}

wait_channels(){
  local limit="${1:-180}" i t23=0 t22=0
  say "===== 等待通道（172.16.42.1:23 telnet / :22 ssh，最长 ${limit}s）====="
  for i in $(seq 1 "$limit"); do
    [ "$t23" -eq 0 ] && port_open 23 && { say "    telnet 23 就绪 (t+${i}s)"; t23=1; }
    [ "$t22" -eq 0 ] && port_open 22 && { say "    ssh    22 就绪 (t+${i}s)"; t22=1; }
    if [ "$t23" -eq 1 ] && [ "$t22" -eq 1 ]; then
      say "    -> 两条通道都通了"
      return 0
    fi
    [ $((i % 20)) -eq 0 ] && say "    t+${i}s  telnet=${t23}  ssh=${t22}"
    sleep 1
  done
  return 1
}

# ============================================================ 主流程
say "########## safe-run.sh 模式=$MODE ##########"

if [ "$MODE" = "check" ]; then
  read -r M S < <(tr -d '\r' < "$IMG.md5") || die "缺少 $IMG.md5 旁注文件，请先跑 python build-safe.py"
  check_image "$IMG" "$M" "$S"
  say "===== --check：本地校验通过，未接触设备 ====="
  "$FB" devices 2>&1 | sed 's/^/    fastboot: /' | tee -a "$LOG"
  rm -f "$TMP"; exit 0
fi

if [ "$MODE" = "restore" ]; then
  [ -f "$ORIG" ] || die "找不到原厂备份 $ORIG"
  say "===== 恢复原厂 boot ====="
  say "  备份 $(basename "$ORIG")  $(stat -c %s "$ORIG") 字节  md5=$(md5sum "$ORIG" | awk '{print $1}')"
  wait_fastboot 300
  sn_gate
  P=$(getvar_val product 'product: *[A-Za-z0-9_]+' | sed 's/.*: *//') || P=""
  [ "${P:-}" = "lmi" ] || die "product 不是 lmi（读到 ${P:-空}），停止"
  link_health
  fb_run 400 "flash boot(原厂)" flash boot "$ORIG"
  say "===== 静置 30 秒 ====="
  for i in 1 2 3; do sleep 10; say "    已静置 $((i*10))s / 30s"; done
  fb_run 60 "reboot" reboot
  say "已刷回原厂 boot 并重启。手机应回到 Android。"
  rm -f "$TMP"; exit 0
fi

# ---------- run ----------
read -r M S < <(tr -d '\r' < "$IMG.md5") || die "缺少 $IMG.md5 旁注文件，请先跑 python build-safe.py"
check_image "$IMG" "$M" "$S"

wait_fastboot 300
sn_gate

say "===== 设备核对 ====="
P=$(getvar_val product 'product: *[A-Za-z0-9_]+' | sed 's/.*: *//') || P=""
say "    product = ${P:-（读不到）}"
[ "${P:-}" = "lmi" ] || die "product 不是 lmi，停止"
BS=$(getvar_val partition-size:boot '0x[0-9a-fA-F]+') || BS=""
say "    boot 分区 = ${BS:-（读不到）}"
[ "${BS:-}" = "0x8000000" ] || die "boot 分区大小异常（期望 0x8000000）"

link_health

say "===== 刷 boot（安全版）====="
fb_run 400 "flash boot" flash boot "$IMG"
say "===== 静置 30 秒（ABL 异步写盘）====="
for i in 1 2 3; do sleep 10; say "    已静置 $((i*10))s / 30s"; done

say "===== 重启 ====="
fb_run 60 "reboot" reboot

say "===== 观测 ====="
if wait_channels 180; then
  say ""
  say "============================================================"
  say " 起来了。现在可以："
  say "   ssh -i .ssh/lmi_key charleschan@172.16.42.1"
  say "   telnet 172.16.42.1        （无密码 root shell，兜底用）"
  say ""
  say " 查看引导日志（安全版会把日志写进 rootfs）："
  say "   ssh ... 'cat /lmi-boot.log'"
  say ""
  say " 确认一切正常、想切回完整系统："
  say "   ssh ... 'sudo touch /lmi-go-switch' 然后重启"
  say "   （镜像会自动 switch_root 交棒给完整系统；不想切就别建这个文件）"
  say "============================================================"
  rm -f "$TMP"; exit 0
else
  say "!!! 180s 内 telnet 没起来"
  say "!!! 只读诊断："
  "$FB" devices 2>&1 | sed 's/^/    fastboot: /' | tee -a "$LOG"
  ipconfig 2>/dev/null | grep -B2 -A2 "172\.16\.42" | tee -a "$LOG"
  say ""
  say "!!! 排查顺序："
  say "!!!  1) 设备管理器里有没有 RNDIS 网卡 / COM 口 —— 没有说明 gadget 没枚举"
  say "!!!  2) ipconfig 有没有 172.16.42.x —— 没有就手动设静态 IP 172.16.42.2/24"
  say "!!!  3) 电量是否还低于 20% —— 低电量开机可能直接掉压"
  say "!!!  想退回 Android：bash safe-run.sh --restore"
  rm -f "$TMP"; exit 2
fi
