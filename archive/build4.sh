#!/bin/bash
set -u
export HOME=/home/charleschan
cd /home/charleschan/pmbootstrap || exit 1
export http_proxy= https_proxy= HTTP_PROXY= HTTPS_PROXY=
P=/home/charleschan/.local/var/pmbootstrap/packages/edge/aarch64

echo "=== STEP A: zap native chroot (修复挂载状态) ==="
./pmbootstrap.py -y zap -n 2>&1 | tail -8

echo "=== STEP B: index ==="
./pmbootstrap.py -y index 2>&1 | tail -12

echo "=== STEP C: APKINDEX 校验 ==="
if [ -f "$P/APKINDEX.tar.gz" ]; then
  rm -rf /tmp/idxlocal; mkdir -p /tmp/idxlocal
  tar -xzf "$P/APKINDEX.tar.gz" -C /tmp/idxlocal
  if grep -aq "linux-xiaomi-lmi" /tmp/idxlocal/APKINDEX; then
    echo "INDEX_OK"
  else
    echo "INDEX_MISSING_KERNEL"; exit 1
  fi
else
  echo "NO_APKINDEX"; exit 1
fi

echo "=== STEP D: build device-xiaomi-lmi ==="
./pmbootstrap.py -y build --lax device-xiaomi-lmi 2>&1 | tail -35
echo "=== STEP E: 仓库内容 ==="
ls -lh "$P"
