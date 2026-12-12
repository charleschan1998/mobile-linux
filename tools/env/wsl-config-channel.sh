#!/bin/bash
export HOME=/home/charleschan
cd /home/charleschan/pmbootstrap || exit 1
set -x
./pmbootstrap.py config is_default_channel yes
./pmbootstrap.py config hostname lmi
./pmbootstrap.py config locale C.UTF-8
set +x

echo "=== status ==="
./pmbootstrap.py status 2>&1 | head -20

echo
echo "=== 生成本地包仓库索引 (含预编译内核) ==="
./pmbootstrap.py index 2>&1 | tail -12
