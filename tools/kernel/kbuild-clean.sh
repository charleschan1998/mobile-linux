#!/bin/bash
# 撤销全部调试插桩，编出干净内核
set -uo pipefail

SRC=/home/charleschan/kernel-src
TOP=android_kernel_xiaomi_sm8250-a5b3099017ae581aae8bf597b2f9c8c765026af1
BUILD=$SRC/$TOP
OUT=out
MK="make O=$OUT ARCH=arm64 LLVM=1 LLVM_IAS=1"

say() { echo "[clean-kbuild] $*"; }
die() { echo "[clean-kbuild][FAIL] $*"; exit 1; }
cd "$BUILD" || die "进不去 $BUILD"

# 目标文件 -> 备份前缀
restore() {
    local dst="$1" prefix="$2"
    local bak
    bak=$(ls -t /tmp/${prefix}.bak-* 2>/dev/null | head -1)
    if [ -z "$bak" ]; then
        echo "  [skip] $dst 无备份"
        return 0
    fi
    cp "$bak" "$dst" || die "恢复 $dst 失败"
    echo "  [ok] $dst <- $bak"
}

say "恢复原始源码："
restore drivers/staging/qca-wifi-host-cmn/qdf/linux/src/qdf_trace.c qdf_trace.c
restore drivers/staging/qca-wifi-host-cmn/qdf/linux/src/qdf_status.c qdf_status.c
restore drivers/staging/qca-wifi-host-cmn/qdf/linux/src/qdf_lock.c qdf_lock.c
restore drivers/staging/qcacld-3.0/core/hdd/src/wlan_hdd_driver_ops.c wlan_hdd_driver_ops.c
restore drivers/staging/qcacld-3.0/core/hdd/src/wlan_hdd_main.c wlan_hdd_main.c

say "确认无残留探针："
if grep -rn "LMI-INSTR\|LMI2:" drivers/staging/qca-wifi-host-cmn/ drivers/staging/qcacld-3.0/ 2>/dev/null | head -5; then
    say "警告：仍有残留（上面列出）"
else
    say "干净"
fi

NJ=$(nproc)
say "开始编译（-j$NJ，$(date +%H:%M:%S)）"
$MK -j"$NJ" KCFLAGS="-Wno-error" Image > /tmp/kbuild-clean.log 2>&1
rc=$?
if [ $rc -ne 0 ]; then
    echo "[clean-kbuild][FAIL] 编译失败"
    grep -nE "(^|: )(error|fatal error):" /tmp/kbuild-clean.log | head -20
    tail -25 /tmp/kbuild-clean.log
    exit 1
fi
say "编译完成（$(date +%H:%M:%S)）"
md5sum "$OUT/arch/arm64/boot/Image"
strings "$OUT/arch/arm64/boot/Image" | grep -m1 -E "Linux version 4\.19"
say "确认 FALLBACK 仍为 n："
grep -E "^# CONFIG_FW_LOADER_USER_HELPER_FALLBACK|^CONFIG_FW_LOADER_USER_HELPER_FALLBACK" "$OUT/.config"
echo "[clean-kbuild] ALL_DONE"
