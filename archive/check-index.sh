#!/bin/bash
export HOME=/home/charleschan
P=/home/charleschan/.local/var/pmbootstrap/packages/edge/aarch64
echo "=== files ==="
ls -lh "$P"
echo "=== APKINDEX contains? ==="
if [ -f "$P/APKINDEX.tar.gz" ]; then
  mkdir -p /tmp/idxlocal && tar -xzf "$P/APKINDEX.tar.gz" -C /tmp/idxlocal
  grep -ac "linux-xiaomi-lmi" /tmp/idxlocal/APKINDEX || echo "NOT IN INDEX"
else
  echo "no APKINDEX"
fi
echo "=== ls packages/edge ==="
ls -R /home/charleschan/.local/var/pmbootstrap/packages/ 2>/dev/null | head -20
echo "=== what pmbootstrap index did ==="
sed -n '1,40p' /mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45/pmb-build2.log | tr -d '\r'
