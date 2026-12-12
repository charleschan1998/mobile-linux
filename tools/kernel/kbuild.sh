#!/bin/bash
# lmi 内核重编：打开容器所需开关。复刻 pmaports 原始的 LLVM=1 LLVM_IAS=1 配方。
# 用法：STAGE=prep|build|check bash kbuild.sh   （在 WSL 内执行）
set -uo pipefail

SRC=/home/charleschan/kernel-src
WIN_TGZ=/mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45/kernel-src/kernel.tar.gz
TARBALL_SHA=b9d00e0efcb88d613bd65b1f2cd6b75e2b5f0d79b23def0b9c14eb397265e582a580e93cb365d81e7aa167b027920845ff8db798bbf781bbd9e7845e796bd923
PKGDIR=/home/charleschan/.local/var/pmbootstrap/cache_git/pmaports/device/downstream/linux-xiaomi-lmi
CONF=$PKGDIR/config-xiaomi-lmi.aarch64
TOP=android_kernel_xiaomi_sm8250-a5b3099017ae581aae8bf597b2f9c8c765026af1
BUILD=$SRC/$TOP
OUT=out
STAGE=${STAGE:-prep}
MK="make O=$OUT ARCH=arm64 LLVM=1 LLVM_IAS=1"

say() { echo "[kbuild] $*"; }
die() { echo "[kbuild][FAIL] $*"; exit 1; }

if [ "$STAGE" = "prep" ] || [ "$STAGE" = "all" ]; then
  mkdir -p "$SRC"
  if [ ! -f "$SRC/kernel.tar.gz" ]; then
    say "拷贝源码包..."
    cp "$WIN_TGZ" "$SRC/kernel.tar.gz" || die "拷贝失败"
  fi
  say "校验 sha512..."
  GOT=$(sha512sum "$SRC/kernel.tar.gz" | awk '{print $1}')
  [ "$GOT" = "$TARBALL_SHA" ] || die "sha512 不匹配：${GOT:0:16}"
  say "sha512 OK"

  if [ ! -d "$BUILD" ]; then
    say "解压（约 1GB，稍等）..."
    tar -xzf "$SRC/kernel.tar.gz" -C "$SRC" || die "解压失败"
  else
    say "源码已解压，跳过"
  fi
  [ -d "$BUILD" ] || die "找不到 $BUILD"
  cd "$BUILD" || die "进不去"

  say "打补丁..."
  for p in lmi-vfs-mount-diagnostic.patch lmi-rmtfs-mem-node.patch; do
    if patch -p1 --dry-run -R -f < "$PKGDIR/$p" >/dev/null 2>&1; then
      say "  $p 已应用，跳过"
    elif patch -p1 -f < "$PKGDIR/$p" >/dev/null 2>&1; then
      say "  已应用 $p"
    else
      say "  !! $p 应用失败"
    fi
  done

  say "复制 config 并打开容器开关（O=$OUT 构建读的是 $OUT/.config）..."
  # O= 构建要求源码树干净：源码目录里不能有 .config / include/config / generated
  rm -f "$BUILD/.config"
  rm -rf "$BUILD/include/config" "$BUILD/arch/arm64/include/generated"
  mkdir -p "$BUILD/$OUT"
  CFGT="$BUILD/$OUT/.config"
  cp "$CONF" "$CFGT"
  flip() {
    local sym=$1
    if grep -q "^# CONFIG_${sym} is not set" "$CFGT"; then
      sed -i "s/^# CONFIG_${sym} is not set/CONFIG_${sym}=y/" "$CFGT"
      say "  $sym: 关 -> 开"
    elif grep -q "^CONFIG_${sym}=y" "$CFGT"; then
      say "  $sym: 本来就是开"
    else
      echo "CONFIG_${sym}=y" >> "$CFGT"
      say "  $sym: 无此行，已追加"
    fi
  }
  # SYSVIPC/POSIX_MQUEUE 是 IPC_NS 的前置依赖（IPC_NS depends on SYSVIPC || POSIX_MQUEUE）
  # ADDRTYPE/BRIDGE_NETFILTER 是 docker 端口映射与桥接过滤要用到的
  for s in SYSVIPC POSIX_MQUEUE PID_NS IPC_NS USER_NS \
           CGROUP_DEVICE CGROUP_PIDS CGROUP_SCHED CGROUP_CPUACCT CGROUP_NET_CLASSID \
           NETFILTER_XT_MATCH_ADDRTYPE BRIDGE_NETFILTER; do
    flip "$s"
  done

  say "olddefconfig（LLVM=1）..."
  $MK olddefconfig > /tmp/koldcfg.log 2>&1 || { tail -20 /tmp/koldcfg.log; die "olddefconfig 失败"; }
  say "核对关键开关："
  for s in NAMESPACES PID_NS IPC_NS UTS_NS NET_NS USER_NS SYSVIPC POSIX_MQUEUE \
           CGROUPS CGROUP_DEVICE CGROUP_PIDS CGROUP_FREEZER CGROUP_SCHED \
           CGROUP_CPUACCT MEMCG BLK_CGROUP OVERLAY_FS VETH BRIDGE \
           SECCOMP SECCOMP_FILTER NF_NAT IP_NF_NAT IP_NF_TARGET_MASQUERADE \
           NETFILTER_XT_MATCH_ADDRTYPE BRIDGE_NETFILTER; do
    v=$(grep -E "^(# )?CONFIG_${s}(=| is not set)" "$OUT/.config" | tail -1)
    [ -z "$v" ] && v="(无此行)"
    printf "  %-18s %s\n" "$s" "$v"
  done
fi

if [ "$STAGE" = "build" ] || [ "$STAGE" = "all" ]; then
  cd "$BUILD" || die "进不去"
  NJ=$(nproc)
  say "开始编译 Image（-j$NJ，$(date +%H:%M:%S)）..."
  $MK -j"$NJ" KCFLAGS="-Wno-error" Image > /tmp/kbuild-out.log 2>&1
  rc=$?
  if [ $rc -ne 0 ]; then
    echo "[kbuild][FAIL] 编译失败，错误摘要："
    grep -nE "(^|: )(error|fatal error):" /tmp/kbuild-out.log | head -25
    echo "  --- 最后 30 行 ---"
    tail -30 /tmp/kbuild-out.log
    echo "[kbuild] 完整日志 /tmp/kbuild-out.log（$(wc -l < /tmp/kbuild-out.log) 行）"
    exit 1
  fi
  say "编译完成（$(date +%H:%M:%S)）"
  ls -la "$OUT/arch/arm64/boot/Image"
fi

if [ "$STAGE" = "check" ]; then
  cd "$BUILD" || die "进不去"
  IMG=$OUT/arch/arm64/boot/Image
  [ -f "$IMG" ] || die "没有 $IMG"
  ls -la "$IMG"
  say "ARM64 Image magic（0x38 处应为 644d5241 'ARM\\x64'）："
  od -An -tx1 -j 56 -N 4 "$IMG"
  say "内核版本串："
  strings "$IMG" | grep -m2 -E "Linux version 4\.19"
fi
