#!/bin/bash
# 在现有 out/.config 基础上补开 CONFIG_CNSS_QCA6390，然后重编 Image
set -uo pipefail

SRC=/home/charleschan/kernel-src
TOP=android_kernel_xiaomi_sm8250-a5b3099017ae581aae8bf597b2f9c8c765026af1
BUILD=$SRC/$TOP
OUT=out
MK="make O=$OUT ARCH=arm64 LLVM=1 LLVM_IAS=1"

say() { echo "[wifi-kbuild] $*"; }
die() { echo "[wifi-kbuild][FAIL] $*"; exit 1; }

cd "$BUILD" || die "进不去 $BUILD"

say "编译前："
grep -nE "CONFIG_CNSS_QCA6390|CONFIG_CNSS_QCA6490|CONFIG_QCA_CLD_WLAN=" "$OUT/.config"

sed -i 's/^# CONFIG_CNSS_QCA6390 is not set$/CONFIG_CNSS_QCA6390=y/' "$OUT/.config"
grep -q "^CONFIG_CNSS_QCA6390=y" "$OUT/.config" || die "sed 没生效"
say "已改为 CONFIG_CNSS_QCA6390=y"

say "olddefconfig..."
$MK olddefconfig > /tmp/koldcfg-wifi.log 2>&1 || { tail -20 /tmp/koldcfg-wifi.log; die "olddefconfig 失败"; }

say "olddefconfig 后核对："
for s in CNSS_QCA6390 QCA_CLD_WLAN CNSS2 CNSS_QMI_SVC CNSS_UTILS CNSS_GENL MHI_QCOM WLAN; do
  v=$(grep -E "^(# )?CONFIG_${s}(=| is not set)" "$OUT/.config" | tail -1)
  printf "  %-16s %s\n" "$s" "${v:-(无此行)}"
done

NJ=$(nproc)
say "开始编译 Image（-j$NJ，$(date +%H:%M:%S)）"
$MK -j"$NJ" KCFLAGS="-Wno-error" Image > /tmp/kbuild-wifi.log 2>&1
rc=$?
if [ $rc -ne 0 ]; then
  echo "[wifi-kbuild][FAIL] 编译失败"
  grep -nE "(^|: )(error|fatal error):" /tmp/kbuild-wifi.log | head -20
  echo "  --- 最后 25 行 ---"
  tail -25 /tmp/kbuild-wifi.log
  exit 1
fi
say "编译完成（$(date +%H:%M:%S)）"
ls -l "$OUT/arch/arm64/boot/Image"
say "版本串："
strings "$OUT/arch/arm64/boot/Image" | grep -m1 -E "Linux version 4\.19"
