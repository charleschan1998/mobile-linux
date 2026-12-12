#!/bin/bash
set -u
export HOME=/home/charleschan
cd /home/charleschan/pmbootstrap || exit 1
export http_proxy= https_proxy= HTTP_PROXY= HTTPS_PROXY=
W=/home/charleschan/.local/var/pmbootstrap
OUT=/mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45/images

echo "=== deviceinfo 刷机分区定义 ==="
grep -E "flash_|generate_bootimg|bootimg" "$W/cache_git/pmaports/device/downstream/device-xiaomi-lmi/deviceinfo"

echo
echo "=== 清掉上次的 --split 产物 ==="
rm -f "$OUT"/*.img
ls -lh "$OUT"

echo
echo "=== install（合并镜像 --no-split，密码 lmi2026） ==="
./pmbootstrap.py -y install --no-split --password lmi2026 --no-firewall 2>&1 | tail -30
echo "install_rc=$?"

echo
echo "=== 收集 ==="
mkdir -p "$OUT"
sudo find "$W" -maxdepth 6 -name "xiaomi-lmi*.img" -size +2M 2>/dev/null
for f in $(sudo find "$W" -maxdepth 6 -name "xiaomi-lmi.img" -o -maxdepth 6 -name "xiaomi-lmi-*.img" -size +2M 2>/dev/null | sort -u); do
  b=$(basename "$f"); sudo cp -f "$f" "$OUT/$b" && echo "copied $b"
done
sudo cp -f "$W/chroot_rootfs_xiaomi-lmi/boot/boot.img" "$OUT/boot-android.img" && echo "copied boot-android.img"
sudo chown -R charleschan:charleschan "$OUT" 2>/dev/null
echo
ls -lh "$OUT"
for f in "$OUT"/*.img; do echo "--- $(basename "$f")"; file "$f"; done
echo "DONE @ $(date -u +%H:%M:%S)"
