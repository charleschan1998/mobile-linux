#!/bin/bash
set -u
export HOME=/home/charleschan
cd /home/charleschan/pmbootstrap || exit 1

echo "########## STEP 1: index (建 native chroot + 本地包索引) ##########"
./pmbootstrap.py -y index 2>&1 | tail -25
echo "index_rc=$?"

echo
echo "########## STEP 2: build device-xiaomi-lmi ##########"
./pmbootstrap.py -y build device-xiaomi-lmi 2>&1 | tail -30
echo "build_rc=$?"

echo
echo "########## STEP 3: 本地仓库内容 ##########"
ls -lh /home/charleschan/.local/var/pmbootstrap/packages/aarch64/ 2>/dev/null
