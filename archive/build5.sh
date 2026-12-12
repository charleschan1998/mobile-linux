#!/bin/bash
set -u
export HOME=/home/charleschan
cd /home/charleschan/pmbootstrap || exit 1
export http_proxy= https_proxy= HTTP_PROXY= HTTPS_PROXY=
P=/home/charleschan/.local/var/pmbootstrap/packages/edge/aarch64

echo "=== 清掉 ADB 格式的旧内核包（index 不支持） ==="
rm -f "$P"/linux-xiaomi-lmi-4.19.325-r8.apk
rm -rf /home/charleschan/.local/var/pmbootstrap/packages/aarch64
ls -lh "$P"

echo "=== build linux-xiaomi-lmi (预打包，不编译) ==="
./pmbootstrap.py -y build --lax --arch aarch64 linux-xiaomi-lmi 2>&1 | tail -25
echo "--- 仓库 ---"
ls -lh "$P"

echo "=== index ==="
./pmbootstrap.py -y index 2>&1 | tail -10
if [ -f "$P/APKINDEX.tar.gz" ]; then
  rm -rf /home/charleschan/idxlocal; mkdir -p /home/charleschan/idxlocal
  tar -xzf "$P/APKINDEX.tar.gz" -C /home/charleschan/idxlocal
  if grep -aq "linux-xiaomi-lmi" /home/charleschan/idxlocal/APKINDEX; then
    echo "INDEX_OK"
  else
    echo "INDEX_MISSING_KERNEL"; exit 1
  fi
else
  echo "NO_APKINDEX"; exit 1
fi

echo "=== build device-xiaomi-lmi ==="
./pmbootstrap.py -y build --lax device-xiaomi-lmi 2>&1 | tail -40
echo "=== 最终仓库 ==="
ls -lh "$P"
