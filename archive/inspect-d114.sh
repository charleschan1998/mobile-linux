#!/bin/bash
export HOME=/home/charleschan
D=/home/charleschan/k30repo/artifacts/d114-pmaports
echo "=== d114 device APKBUILD head ==="
sed -n '1,60p' "$D/device-xiaomi-lmi/APKBUILD"
echo
echo "=== d114 files ==="
ls -1 "$D/device-xiaomi-lmi/" "$D/linux-xiaomi-lmi/" 2>&1
