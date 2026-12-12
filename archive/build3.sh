#!/bin/bash
set -u
export HOME=/home/charleschan
cd /home/charleschan/pmbootstrap || exit 1
export http_proxy= https_proxy= HTTP_PROXY= HTTPS_PROXY=
P=/home/charleschan/.local/var/pmbootstrap/packages/edge/aarch64

# 清理残留的 kernel 源码下载（避免误触发源码编译）
sudo rm -f /home/charleschan/.local/var/pmbootstrap/chroot_native/var/cache/distfiles/linux-xiaomi-lmi-*.tar.gz.part 2>/dev/null

echo "=== shutdown (清理挂载/残留进程) ==="
./pmbootstrap.py shutdown 2>&1 | tail -5

echo "=== index ==="
./pmbootstrap.py -y index 2>&1 | tail -15

echo "=== APKINDEX check ==="
if [ -f "$P/APKINDEX.tar.gz" ]; then
  rm -rf /tmp/idxlocal; mkdir -p /tmp/idxlocal
  tar -xzf "$P/APKINDEX.tar.gz" -C /tmp/idxlocal
  if grep -aq "linux-xiaomi-lmi" /tmp/idxlocal/APKINDEX; then
    echo "INDEX_OK: linux-xiaomi-lmi present"
  else
    echo "INDEX_MISSING_KERNEL"; exit 1
  fi
else
  echo "NO_APKINDEX"; exit 1
fi

echo "=== build device-xiaomi-lmi ==="
./pmbootstrap.py -y build --lax device-xiaomi-lmi 2>&1 | tail -35
echo "=== done, repo: ==="
ls -lh "$P"
