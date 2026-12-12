#!/bin/bash
set -u
export HOME=/home/charleschan
cd /home/charleschan/pmbootstrap || exit 1
export http_proxy= https_proxy= HTTP_PROXY= HTTPS_PROXY=
P=/home/charleschan/.local/var/pmbootstrap/packages/edge/aarch64
sudo rm -f /home/charleschan/.local/var/pmbootstrap/tmp/apk_progress_fifo

echo "=== 仓库初始状态 ==="
ls -lh "$P" 2>&1

echo "=== build linux-xiaomi-lmi (预打包) ==="
./pmbootstrap.py -y build --lax --arch aarch64 linux-xiaomi-lmi 2>&1 | tail -25
echo "--- 仓库 ---"
ls -lh "$P" 2>&1

echo "=== index ==="
./pmbootstrap.py -y index 2>&1 | tail -8
if [ -f "$P/APKINDEX.tar.gz" ]; then
  rm -rf /home/charleschan/idxlocal; mkdir -p /home/charleschan/idxlocal
  tar -xzf "$P/APKINDEX.tar.gz" -C /home/charleschan/idxlocal
  if grep -aq "linux-xiaomi-lmi" /home/charleschan/idxlocal/APKINDEX; then echo "INDEX_OK"; else echo "INDEX_MISSING_KERNEL"; exit 1; fi
else
  echo "NO_APKINDEX"; exit 1
fi

echo "=== build device-xiaomi-lmi ==="
./pmbootstrap.py -y build --lax device-xiaomi-lmi 2>&1 | tail -40
echo "=== 最终仓库 ==="
ls -lh "$P" 2>&1
