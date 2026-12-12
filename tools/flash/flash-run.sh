#!/bin/bash
# ============================================================================
# lmi 刷写执行器
# 设计要点（针对今晚每一次失败）：
#   1. 每条 fastboot 都必须同时满足三个条件才算成功：
#        a) 输出非空  b) 不含 FAILED/error/no link/Invalid  c) 含 "Finished. Total time:"
#      任一不满足 → 立刻中止，绝不执行后续步骤。
#   2. 每次写分区后必须"静置 + 连续 3 次 getvar 正常应答"才允许下一步。
#   3. 只操作 boot 与 userdata 两个分区，绝不 erase，绝不碰 persist/super/xbl/abl 等。
#   4. 观测只用系统自带命令（fastboot/adb/ipconfig/ping），不依赖 shell 调 PowerShell。
#
# 用法：
#   bash flash-run.sh --check          只做前置检查与镜像校验，不刷任何东西
#   bash flash-run.sh                  刷 pmOS 镜像（默认）
#   bash flash-run.sh --control        刷对照组（原厂内核 + 我们的 initramfs）
#   bash flash-run.sh --rollback       恢复原厂 boot
# ============================================================================
set -u
set -o pipefail

ROOT="/c/Users/85254/WorkBuddy/2026-12-09-20-01-45"
FB="$ROOT/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
ADB="/c/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/adb.exe"
LOG="$ROOT/flash-run.log"

BOOT_PMOS="$ROOT/images/boot-gzip-pmos.img"
BOOT_CTRL="$ROOT/images/boot-gzip-stock.img"
BOOT_STOCK="$ROOT/backup/boot-android-original.img"     # 原厂 boot 分区完整转储，用于回滚
USERDATA="$ROOT/images/xiaomi-lmi.sparse.img"
BOOT_SIZE_EXPECT="0x8000000"
PRODUCT_EXPECT="lmi"

MODE="pmos"
FB_LAST=""
case "${1:-}" in
  --check)    MODE="check" ;;
  --control)  MODE="control" ;;
  --rollback) MODE="rollback" ;;
  "")         MODE="pmos" ;;
  *) echo "未知参数 $1"; exit 64 ;;
esac

mkdir -p "$ROOT"
: > "$LOG"
say(){ echo "$(date +%H:%M:%S)  $*" | tee -a "$LOG"; }
die(){ say "!!! 中止：$*"; say "!!! 未执行的操作一律不执行，设备保持现状"; exit 1; }

# ---------- 前置：文件存在性与 md5 ----------
need_file(){ [ -f "$1" ] || die "文件不存在: $1"; }
md5of(){ md5sum "$1" | awk '{print $1}'; }

# ---------- 严格 fastboot 执行 ----------
# 用法: fb_call <超时秒> <描述> <参数...>
fb_call(){
  local tmo="$1"; shift
  local desc="$1"; shift
  local out rc
  out=$(timeout "$tmo" "$FB" "$@" 2>&1); rc=$?
  out=$(printf '%s' "$out" | tr -d '\r')
  say "--- $desc  (fastboot $*)"
  if [ -n "$out" ]; then printf '%s\n' "$out" | sed 's/^/    | /' | tee -a "$LOG" >/dev/null; fi
  [ -z "$out" ] && die "$desc：输出为空（超时 rc=$rc）"
  if printf '%s' "$out" | grep -qiE 'FAILED|error|no link|Invalid|not found|unknown command'; then
    FB_LAST="$out"; return 1
  fi
  printf '%s' "$out" | grep -q "Finished. Total time" || die "$desc：缺少 Finished 标记"
  say "    -> 成功"
  return 0
}

# 必须成功版
fb_req(){
  fb_call "$@" || die "$( printf '%s' "$FB_LAST" | head -3 | tr '\n' ' ' )"
}

# ---------- 等待设备进 fastboot ----------
wait_fastboot(){
  local limit="${1:-300}" i
  say "===== 等待 fastboot（最长 ${limit}s，不需要按键以外任何配合）====="
  for i in $(seq 1 "$limit"); do
    if "$FB" devices 2>/dev/null | tr -d '\r' | grep -q "fastboot"; then
      local dev; dev=$("$FB" devices 2>/dev/null | tr -d '\r' | awk 'NF{print $1; exit}')
      say "    发现设备: $dev  (t+${i}s)"
      return 0
    fi
    [ $((i % 15)) -eq 0 ] && say "    t+${i}s 仍在等待…"
    sleep 1
  done
  die "等待 ${limit}s 仍未出现 fastboot 设备"
}

# ---------- 写盘后的通道屏障 ----------
barrier(){
  local tag="$1" ok=0 i out
  say "===== 通道屏障[$tag]：要求连续 3 次 getvar 正常 ====="
  for i in $(seq 1 24); do
    out=$(timeout 12 "$FB" getvar partition-size:boot 2>&1 | tr -d '\r')
    if printf '%s' "$out" | grep -q "partition-size:boot" && \
       ! printf '%s' "$out" | grep -qiE 'FAILED|no link'; then
      ok=$((ok+1)); say "    第${i}次 正常 ($ok/3)"
      if [ "$ok" -ge 3 ]; then say "    -> 通道稳定"; return 0; fi
    else
      ok=0; say "    第${i}次 无响应/断链，计数清零"
    fi
    sleep 5
  done
  die "通道屏障[$tag] 未通过（ABL 可能仍在写 UFS；此时拔插数据线重试最有效）"
}

# ============================== 主流程 ==============================
say "########## flash-run.sh 模式=$MODE ##########"

case "$MODE" in
  check)  TARGET_IMG="$BOOT_PMOS"; DO_USERDATA=0 ;;
  pmos)   TARGET_IMG="$BOOT_PMOS"; DO_USERDATA=1 ;;
  control) TARGET_IMG="$BOOT_CTRL"; DO_USERDATA=1 ;;
  rollback) TARGET_IMG="$BOOT_STOCK"; DO_USERDATA=0 ;;
esac

# ---- 镜像本地校验（不需要设备）----
say "===== 本地镜像校验 ====="
need_file "$TARGET_IMG"
SZ=$(stat -c %s "$TARGET_IMG")
MD5=$(md5of "$TARGET_IMG")
say "    $TARGET_IMG"
say "    大小=$SZ  md5=$MD5"
[ $((SZ % 4096)) -eq 0 ] || die "镜像大小不是 4096 整数倍，header 可能损坏"
python3 - "$TARGET_IMG" "$MODE" <<'PY' || die "镜像结构自检失败"
import sys, struct
p=sys.argv[1]; mode=sys.argv[2]
d=open(p,'rb').read()
assert d[:8]==b'ANDROID!', "magic 不是 ANDROID!"
pg=struct.unpack_from("<I",d,36)[0]; ks=struct.unpack_from("<I",d,8)[0]
rs=struct.unpack_from("<I",d,16)[0]; hv=struct.unpack_from("<I",d,40)[0]
assert pg==4096 and hv==2, f"page/hv 异常 {pg}/{hv}"
ro=pg+((ks+pg-1)//pg)*pg
assert d[ro:ro+2]==b'\x1f\x8b', "ramdisk 不是 gzip（4.19 内核解不开）"
cmd=d[0x40:0x240]
if mode in ("pmos","control","check"):
    assert b'pmos_root_uuid' in cmd, "cmdline 缺 pmos_root_uuid"
if mode in ("pmos","control","check"):
    print("    结构自检 OK: page=4096 hv=2 ramdisk=gzip cmdline含pmos_root_uuid")
else:
    print("    结构自检 OK: page=4096 hv=2 ramdisk=gzip (回滚模式不检查 pmos uuid)")
PY

if [ "$DO_USERDATA" = "1" ]; then
  need_file "$USERDATA"
  USZ=$(stat -c %s "$USERDATA")
  say "    userdata 镜像: $USERDATA  大小=$USZ  md5=$(md5of "$USERDATA")"
  [ "$USZ" -gt 100000000 ] || die "userdata 镜像过小，疑似不完整"
fi

if [ "$MODE" = "check" ]; then
  say "===== --check 模式：以上为全部动作，未对设备做任何写入 ====="
  exit 0
fi

# ---- 设备就绪 ----
wait_fastboot "${WAIT_LIMIT:-300}"

say "===== 设备信息核对 ====="
P=$(timeout 15 "$FB" getvar product 2>&1 | tr -d '\r' | grep -oE 'product: *[A-Za-z0-9_]+' | head -1 | sed 's/.*: *//')
say "    product = ${P:-（读不到）}"
[ "${P:-}" = "$PRODUCT_EXPECT" ] || die "product 不是 $PRODUCT_EXPECT，刷错机型风险，停止"
BS=$(timeout 15 "$FB" getvar partition-size:boot 2>&1 | tr -d '\r' | grep -oE '0x[0-9a-fA-F]+' | head -1)
say "    boot 分区大小 = ${BS:-（读不到）}"
[ "${BS:-}" = "$BOOT_SIZE_EXPECT" ] || die "boot 分区大小异常（期望 $BOOT_SIZE_EXPECT），停止"

# ---- 1) 刷 boot ----
say "===== 步骤 1/4：刷 boot ====="
fb_req 400 "flash boot" flash boot "$TARGET_IMG"
say "===== 步骤 2/4：静置 90 秒，让 ABL 真正把数据写进 UFS ====="
for i in $(seq 1 9); do sleep 10; say "    已静置 $((i*10))s / 90s"; done
barrier "写 boot 后"

# ---- 3) 刷 userdata ----
if [ "$DO_USERDATA" = "1" ]; then
  say "===== 步骤 3/4：刷 userdata（sparse，物理 678.9 MiB / 逻辑 1426 MiB）====="
  fb_req 900 "flash userdata" flash userdata "$USERDATA"
  say "===== 静置 120 秒 ====="
  for i in $(seq 1 12); do sleep 10; say "    已静置 $((i*10))s / 120s"; done
  barrier "写 userdata 后"
else
  say "===== 步骤 3/4：跳过 userdata（本模式不需要）====="
fi

# ---- 4) 重启并观测 ----
say "===== 步骤 4/4：重启 ====="
fb_req 60 "reboot" reboot

say "===== 观测 120 秒 ====="
say "    判定通道：1) IP 是否为 172.16.42.x  2) 能否 ping 通 172.16.42.1  3) adb  4) fastboot"
prev=""; hit=0
for i in $(seq 1 24); do
  fa=$("$FB" devices 2>/dev/null | tr -d '\r' | awk 'NF{printf "%s ",$1}')
  aa=$("$ADB" devices 2>/dev/null | awk 'NR>1&&NF{printf "%s(%s) ",$1,$2}')
  ip=$(ipconfig 2>/dev/null | grep -c "172\.16\.42\." || true)
  pg_ok=0
  if ping -n 1 -w 900 172.16.42.1 >/dev/null 2>&1; then pg_ok=1; fi
  cur="fb=[$fa] adb=[$aa] ip172=[$ip] ping=[$pg_ok]"
  if [ "$cur" != "$prev" ]; then say "    第${i}次 $cur"; prev="$cur"; fi
  if [ "${ip:-0}" -gt 0 ] || [ "$pg_ok" = "1" ]; then hit=1; fi
  [ $((i % 6)) -eq 0 ] && say "    第${i}次 心跳（命中=$hit）"
  sleep 5
done

say "########## 结束 ##########"
if [ "$hit" = "1" ]; then
  say "结果：电脑拿到 172.16.42.x 地址 → pmOS 的 USB 网络已起来"
  say "下一步：ssh charleschan@172.16.42.1（密码 lmi2026）"
else
  say "结果：120 秒内没有 172.16.42.x，也没有 adb/fastboot 枚举"
  say "设备当前状态请勿惊慌：boot 分区里已经是本次镜像，可用下面命令回滚原厂"
  say "  bash flash-run.sh --rollback"
fi
