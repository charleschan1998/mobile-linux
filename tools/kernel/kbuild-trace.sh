#!/bin/bash
# 让 qcacld 的 ERROR 级日志强制输出到 dmesg
# 根因：qdf_trace_msg_cmn 只有在 print_ctrl_obj[idx].cat_info[category]
#       .category_verbose_mask 打开时才打印；qcacld 在非 Android 环境
#       下 qdf_print_setup 的默认 mask 不含 ERROR，导致 hdd_err 全部丢失。
# 改动：verbose <= QDF_TRACE_LEVEL_ERROR 时无条件打印。
set -uo pipefail

SRC=/home/charleschan/kernel-src
TOP=android_kernel_xiaomi_sm8250-a5b3099017ae581aae8bf597b2f9c8c765026af1
BUILD=$SRC/$TOP
OUT=out
MK="make O=$OUT ARCH=arm64 LLVM=1 LLVM_IAS=1"
TRACE=drivers/staging/qca-wifi-host-cmn/qdf/linux/src/qdf_trace.c

say() { echo "[trace-kbuild] $*"; }
die() { echo "[trace-kbuild][FAIL] $*"; exit 1; }

cd "$BUILD" || die "进不去 $BUILD"

TS=$(date +%Y%m%d-%H%M%S)
cp "$TRACE" "/tmp/qdf_trace.c.bak-$TS" || die "备份 qdf_trace.c 失败"
say "已备份 -> /tmp/qdf_trace.c.bak-$TS"

python3 - "$TRACE" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
old = """	if (print_ctrl_obj[idx].cat_info[category].category_verbose_mask &
	    QDF_TRACE_LEVEL_TO_MODULE_BITMASK(verbose)) {"""
new = """	if ((print_ctrl_obj[idx].cat_info[category].category_verbose_mask &
	     QDF_TRACE_LEVEL_TO_MODULE_BITMASK(verbose)) ||
	    verbose <= QDF_TRACE_LEVEL_ERROR) {"""
if new in s:
    print("[patch] 已打过补丁，跳过")
elif old in s:
    s = s.replace(old, new, 1)
    open(p, "w").write(s)
    print("[patch] 补丁已应用")
else:
    print("[patch] 未找到目标代码，中止")
    sys.exit(1)
PY
[ $? -ne 0 ] && die "打补丁失败"

say "确认补丁："
grep -n "verbose <= QDF_TRACE_LEVEL_ERROR" "$TRACE" || die "补丁未落地"

NJ=$(nproc)
say "开始编译 Image（-j$NJ，$(date +%H:%M:%S)）"
$MK -j"$NJ" KCFLAGS="-Wno-error" Image > /tmp/kbuild-trace.log 2>&1
rc=$?
if [ $rc -ne 0 ]; then
    echo "[trace-kbuild][FAIL] 编译失败"
    grep -nE "(^|: )(error|fatal error):" /tmp/kbuild-trace.log | head -20
    echo "  --- 最后 25 行 ---"
    tail -25 /tmp/kbuild-trace.log
    exit 1
fi
say "编译完成（$(date +%H:%M:%S)）"
ls -l "$OUT/arch/arm64/boot/Image"
md5sum "$OUT/arch/arm64/boot/Image"
say "版本串："
strings "$OUT/arch/arm64/boot/Image" | grep -m1 -E "Linux version 4\.19"
echo "[trace-kbuild] ALL_DONE"
