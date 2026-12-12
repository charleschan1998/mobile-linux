#!/bin/bash
# 重编 lmi 内核，打开容器所需的内核开关。
# 用法：STAGE=prep|config|build|check bash build-kernel.sh
set -uo pipefail

SRC=/home/charleschan/kernel-src
TARBALL_SHA=b9d00e0e0efcb88d613bd65b1f2cd6b75e2b5f0d79b23def0b9c14eb397265e582a580e93cb365d81e7aa167b027920845ff8db798bbf781bbd9e7845e796bd923
PKGDIR=/home/charleschan/.local/var/pmbootstrap/cache_git/pmaports/device/downstream/linux-xiaomi-lmi
CONF=$PKGDIR/config-xiaomi-lmi.aarch64
WIN_TGZ=/mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45/kernel-src/kernel.tar.gz
TOP=android_kernel_xiaomi_sm8250-a5b3099017ae581aae8bf597b2f9c8c765026af1
BUILD=$SRC/$TOP
STAGE=${STAGE:-prep}

say() { echo "[kbuild] $*"; }
die() { echo "[kbuild][FAIL] $*"; exit 1; }

# ---------------- prep：取源码、校验、打补丁、改配置 ----------------
if [ "$STAGE" = "prep" ] || [ "$STAGE" = "all" ]; then
  mkdir -p "$SRC"
  if [ ! -f "$SRC/kernel.tar.gz" ]; then
    say "从 Windows 侧拷贝源码包..."
    cp "$WIN_TGZ" "$SRC/kernel.tar.gz" || die "拷贝失败"
  fi
  say "校验 sha512..."
  GOT=$(sha512sum "$SRC/kernel.tar.gz" | awk '{print $1}')
  if [ "$GOT" != "$TARBALL_SHA" ]; then
    die "sha512 不匹配：期望前16位 ${TARBALL_SHA:0:16}，实际 ${GOT:0:16}"
  fi
  say "sha512 OK"

  if [ ! -d "$BUILD" ]; then
    say "解压..."
    rm -rf "$SRC/$TOP"
    tar -xzf "$SRC/kernel.tar.gz" -C "$SRC" || die "解压失败"
  else
    say "源码目录已存在，跳过解压"
  fi
  [ -d "$BUILD" ] || die "解压后找不到 $BUILD"

  say "打补丁..."
  cd "$BUILD" || die "进不去 $BUILD"
  for p in lmi-vfs-mount-diagnostic.patch lmi-rmtfs-mem-node.patch; do
    if git apply --check "$PKGDIR/$p" 2>/dev/null; then
      git apply "$PKGDIR/$p" && say "  已应用 $p"
    elif patch -p1 --dry-run < "$PKGDIR/$p" >/dev/null 2>&1; then
      patch -p1 < "$PKGDIR/$p" >/dev/null && say "  已应用（patch） $p"
    else
      say "  $p 似乎已应用或无法应用，继续"
    fi
  done

  say "复制 config 并打开容器开关..."
  cp "$CONF" "$BUILD/.config"
  flip() {
    local sym=$1
    if grep -q "^# CONFIG_${sym} is not set" "$BUILD/.config"; then
      sed -i "s/^# CONFIG_${sym} is not set/CONFIG_${sym}=y/" "$BUILD/.config"
      say "  $sym: 关 -> 开"
    elif grep -q "^CONFIG_${sym}=y" "$BUILD/.config"; then
      say "  $sym: 本来就是开"
    else
      echo "CONFIG_${sym}=y" >> "$BUILD/.config"
      say "  $sym: 配置里没有该行，已追加（olddefconfig 会校验）"
    fi
  }
  for s in PID_NS USER_NS CGROUP_DEVICE CGROUP_PIDS IPC_NS CGROUP_SCHED CGROUP_CPUACCT; do
    flip "$s"
  done
fi

# ---------------- config：olddefconfig 并核对 ----------------
if [ "$STAGE" = "config" ] || [ "$STAGE" = "all" ]; then
  cd "$BUILD" || die "进不去 $BUILD"
  say "olddefconfig（GCC 交叉）..."
  make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig >/tmp/koldcfg.log 2>&1 \
    || { tail -20 /tmp/koldcfg.log; die "olddefconfig 失败"; }
  say "核对关键开关："
  for s in PID_NS IPC_NS UTS_NS NET_NS USER_NS CGROUPS CGROUP_DEVICE CGROUP_PIDS \
           CGROUP_FREEZER CGROUP_SCHED CGROUP_CPUACCT MEMCG OVERLAY_FS VETH BRIDGE \
           SECCOMP SECCOMP_FILTER NF_NAT IP_NF_NAT; do
    v=$(grep -E "^(# )?CONFIG_${s}(=| is not set)" .config | tail -1)
    [ -z "$v" ] && v="(无此行)"
    printf "  %-18s %s\n" "$s" "$v"
  done
  say "ARM64 基本项："
  grep -E "^CONFIG_ARM64=|^CONFIG_64BIT=|^CONFIG_CMDLINE=" .config | head -3
fi

# ---------------- build ----------------
if [ "$STAGE" = "build" ] || [ "$STAGE" = "all" ]; then
  cd "$BUILD" || die "进不去 $BUILD"
  JOBS=$(nproc)
  say "开始编译 Image（-j$JOBS，$(date +%H:%M:%S)）..."
  # GCC 13 编译 4.19 会碰到一批新告警被当错误，先统一降级
  KCF="-Wno-error -Wno-error=array-bounds -Wno-error=stringop-overflow -Wno-error=stringop-truncation -Wno-error=unused-but-set-variable -Wno-error=attribute-warning -Wno-error=dangling-pointer -Wno-error=enum-conversion -Wno-error=misleading-indentation"
  make -j"$JOBS" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- KCFLAGS="$KCF" Image \
    >/tmp/kbuild-out.log 2>&1
  rc=$?
  if [ $rc -ne 0 ]; then
    echo "[kbuild][FAIL] 编译失败，最后 60 行："
    tail -60 /tmp/kbuild-out.log
    echo "[kbuild] 完整日志：/tmp/kbuild-out.log"
    exit 1
  fi
  say "编译完成（$(date +%H:%M:%S)），产物："
  ls -la arch/arm64/boot/Image
fi

# ---------------- check ----------------
if [ "$STAGE" = "check" ]; then
  cd "$BUILD" || die "进不去 $BUILD"
  IMG=arch/arm64/boot/Image
  [ -f "$IMG" ] || die "没有 $IMG"
  ls -la "$IMG"
  say "Image 头（ARM64 magic 在 0x38）："
  xxd -s 0x38 -l 4 "$IMG"
  say "内核版本串："
  strings "$IMG" | grep -m3 -E "Linux version 4\.19"
fi
