#!/bin/bash
# 打开 cnss2 / MHI / debugfs 调试开关，重编 Image 以获取完整 probe 日志
set -uo pipefail

SRC=/home/charleschan/kernel-src
TOP=android_kernel_xiaomi_sm8250-a5b3099017ae581aae8bf597b2f9c8c765026af1
BUILD=$SRC/$TOP
OUT=out
MK="make O=$OUT ARCH=arm64 LLVM=1 LLVM_IAS=1"

say() { echo "[dbg-kbuild] $*"; }
die() { echo "[dbg-kbuild][FAIL] $*"; exit 1; }

cd "$BUILD" || die "进不去 $BUILD"

flip() {
  local sym=$1
  if grep -q "^# CONFIG_${sym} is not set" "$OUT/.config"; then
    sed -i "s/^# CONFIG_${sym} is not set/CONFIG_${sym}=y/" "$OUT/.config"
    say "  $sym: 关 -> 开"
  elif grep -q "^CONFIG_${sym}=y" "$OUT/.config"; then
    say "  $sym: 本来就是开"
  else
    echo "CONFIG_${sym}=y" >> "$OUT/.config"
    say "  $sym: 无此行，已追加"
  fi
}

say "打开调试开关："
for s in CNSS2_DEBUG MHI_DEBUG DEBUG_FS; do flip "$s"; done

say "olddefconfig..."
$MK olddefconfig > /tmp/koldcfg-dbg.log 2>&1 || { tail -20 /tmp/koldcfg-dbg.log; die "olddefconfig 失败"; }

say "核对："
for s in CNSS2 CNSS2_DEBUG MHI_BUS MHI_DEBUG DEBUG_FS QCA_CLD_WLAN; do
  v=$(grep -E "^(# )?CONFIG_${s}(=| is not set)" "$OUT/.config" | tail -1)
  printf "  %-16s %s\n" "$s" "${v:-(无此行)}"
done

OLD_SIZE=$(stat -c%s "$OUT/arch/arm64/boot/Image" 2>/dev/null || echo 0)
say "编译前 Image 大小: $OLD_SIZE"

NJ=$(nproc)
say "开始编译（-j$NJ，$(date +%H:%M:%S)）"
$MK -j"$NJ" KCFLAGS="-Wno-error" Image > /tmp/kbuild-dbg.log 2>&1
rc=$?
if [ $rc -ne 0 ]; then
  echo "[dbg-kbuild][FAIL] 编译失败"
  grep -nE "(^|: )(error|fatal error):" /tmp/kbuild-dbg.log | head -20
  tail -25 /tmp/kbuild-dbg.log
  exit 1
fi
say "编译完成（$(date +%H:%M:%S)）"
ls -l "$OUT/arch/arm64/boot/Image"
NEW_SIZE=$(stat -c%s "$OUT/arch/arm64/boot/Image")
say "大小变化: $OLD_SIZE -> $NEW_SIZE (差 $((NEW_SIZE - OLD_SIZE)) 字节)"
strings "$OUT/arch/arm64/boot/Image" | grep -m1 -E "Linux version 4\.19"
