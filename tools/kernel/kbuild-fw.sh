#!/bin/bash
# 关闭 CONFIG_FW_LOADER_USER_HELPER_FALLBACK，让 request_firmware() 直接读文件系统
# 根因：FALLBACK=y 时 request_firmware 不走文件系统，转 sysfs 等用户态喂固件，
#       导致 DSI 驱动超时 Oops 污染 events workqueue，WiFi 固件也读不到。
set -uo pipefail

SRC=/home/charleschan/kernel-src
TOP=android_kernel_xiaomi_sm8250-a5b3099017ae581aae8bf597b2f9c8c765026af1
BUILD=$SRC/$TOP
OUT=out
MK="make O=$OUT ARCH=arm64 LLVM=1 LLVM_IAS=1"

say() { echo "[fw-kbuild] $*"; }
die() { echo "[fw-kbuild][FAIL] $*"; exit 1; }

cd "$BUILD" || die "进不去 $BUILD"

TS=$(date +%Y%m%d-%H%M%S)
cp "$OUT/.config" "/tmp/config-before-fw-$TS" || die "备份 config 失败"
cp "$OUT/arch/arm64/boot/Image" "/tmp/Image-before-fw-$TS" 2>/dev/null
say "已备份 config -> /tmp/config-before-fw-$TS"

say "改前："
grep -nE "CONFIG_FW_LOADER_USER_HELPER" "$OUT/.config"

sed -i 's/^CONFIG_FW_LOADER_USER_HELPER_FALLBACK=y$/# CONFIG_FW_LOADER_USER_HELPER_FALLBACK is not set/' "$OUT/.config"
if grep -q "^CONFIG_FW_LOADER_USER_HELPER_FALLBACK=y" "$OUT/.config"; then
    die "sed 未生效"
fi
say "已置 FALLBACK=n"

say "olddefconfig..."
$MK olddefconfig > /tmp/koldcfg-fw.log 2>&1 || { tail -20 /tmp/koldcfg-fw.log; die "olddefconfig 失败"; }

say "改后核对："
grep -nE "CONFIG_FW_LOADER" "$OUT/.config"
if grep -q "^CONFIG_FW_LOADER_USER_HELPER_FALLBACK=y" "$OUT/.config"; then
    die "olddefconfig 又把 FALLBACK 打开了，中止"
fi
say "确认 FALLBACK 仍为 n"

NJ=$(nproc)
say "开始编译 Image（-j$NJ，$(date +%H:%M:%S)）"
$MK -j"$NJ" KCFLAGS="-Wno-error" Image > /tmp/kbuild-fw.log 2>&1
rc=$?
if [ $rc -ne 0 ]; then
    echo "[fw-kbuild][FAIL] 编译失败"
    grep -nE "(^|: )(error|fatal error):" /tmp/kbuild-fw.log | head -20
    echo "  --- 最后 25 行 ---"
    tail -25 /tmp/kbuild-fw.log
    exit 1
fi
say "编译完成（$(date +%H:%M:%S)）"
ls -l "$OUT/arch/arm64/boot/Image"
md5sum "$OUT/arch/arm64/boot/Image"
say "版本串："
strings "$OUT/arch/arm64/boot/Image" | grep -m1 -E "Linux version 4\.19"
echo "[fw-kbuild] ALL_DONE"
