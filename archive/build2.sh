#!/bin/bash
set -u
export HOME=/home/charleschan
A=/home/charleschan/k30repo/artifacts/lmi-p1/known-good-kernel
K=/home/charleschan/.local/var/pmbootstrap/config_apk_keys
cp -f "$A"/lmi-p1-known-good-kernel.rsa.pub "$K"/lmi-p1-known-good-kernel.rsa.pub
echo "keys now:"; ls "$K" | tail -3
# also refresh local repo copy of the kernel apk (renamed to canonical r8 name)
P=/home/charleschan/.local/var/pmbootstrap/packages/edge/aarch64
mkdir -p "$P"
cp -f "$A"/linux-xiaomi-lmi-4.19.325-r8-p1-known-good.apk "$P"/linux-xiaomi-lmi-4.19.325-r8.apk
ls -lh "$P"
cd /home/charleschan/pmbootstrap || exit 1
export http_proxy= https_proxy= HTTP_PROXY= HTTPS_PROXY=
echo "=== indexing local repo ==="
./pmbootstrap.py -y index 2>&1 | tail -6
echo "=== building device-xiaomi-lmi (aarch64) ==="
./pmbootstrap.py -y build --lax device-xiaomi-lmi 2>&1 | tail -40
echo "BUILD_RC=$?"
echo "=== local repo ==="
ls -lh "$P"
