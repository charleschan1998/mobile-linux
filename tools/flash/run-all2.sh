#!/bin/bash
# 一次到底：预打包内核 -> 设备包 -> 生成 boot/root 镜像 -> 拷到 Windows
# 中途绝不杀进程，出错也继续往下走，最后统一汇报
set -u
export HOME=/home/charleschan
cd /home/charleschan/pmbootstrap || exit 1
export http_proxy= https_proxy= HTTP_PROXY= HTTPS_PROXY=
P=/home/charleschan/.local/var/pmbootstrap/packages/edge/aarch64
W=/home/charleschan/.local/var/pmbootstrap
OUT=/mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45/images

ts() { date -u '+%H:%M:%S'; }
step() { echo; echo "################ [$1] $2 @ $(ts) ################"; }

step 0 "修权限 + 清理残留"
sudo chown -R 12345:12345 /home/charleschan/.local/var/pmbootstrap/packages
sudo chmod -R u+rwX /home/charleschan/.local/var/pmbootstrap/packages
ls -ld /home/charleschan/.local/var/pmbootstrap/packages
sudo pkill -9 -f "apk.static --progress-fd" 2>/dev/null
sudo rm -f "$W/tmp/apk_progress_fifo"
for m in $(mount | awk '/pmbootstrap/ {print $3}' | sort -r); do
  sudo umount -l "$m" 2>/dev/null
done
echo "remained mounts: $(mount | grep -c pmbootstrap)"

step 1 "构建预打包内核 linux-xiaomi-lmi (不编译源码)"
./pmbootstrap.py -y build --lax --arch aarch64 linux-xiaomi-lmi 2>&1 | tail -20
echo "--- repo ---"; ls -lh "$P"

step 2 "生成本地仓库索引"
./pmbootstrap.py -y index 2>&1 | tail -8
if [ -f "$P/APKINDEX.tar.gz" ]; then
  rm -rf /home/charleschan/idxlocal; mkdir -p /home/charleschan/idxlocal
  tar -xzf "$P/APKINDEX.tar.gz" -C /home/charleschan/idxlocal
  if grep -aq "linux-xiaomi-lmi" /home/charleschan/idxlocal/APKINDEX; then
    echo "INDEX_OK"
  else
    echo "INDEX_MISSING_KERNEL -> 停止，避免它去编译内核"; exit 11
  fi
else
  echo "NO_APKINDEX -> 停止"; exit 12
fi

step 3 "构建设备包 device-xiaomi-lmi"
./pmbootstrap.py -y build --lax device-xiaomi-lmi 2>&1 | tail -30
ls -lh "$P"

step 4 "install（生成 boot.img + rootfs 镜像，密码 lmi2026，关闭防火墙）"
./pmbootstrap.py -y install --split --password lmi2026 --no-firewall 2>&1 | tail -40
echo "install_rc=$?"

step 5 "收集镜像并拷到 Windows"
mkdir -p "$OUT"
echo "--- 查找镜像 ---"
sudo find "$W" -maxdepth 6 -name "*.img" -size +2M 2>/dev/null | head -10
for f in $(sudo find "$W" -maxdepth 6 -name "xiaomi-lmi*.img" -size +2M 2>/dev/null); do
  b=$(basename "$f")
  sudo cp -f "$f" "$OUT/$b" && echo "copied $b"
done
sudo chown -R charleschan:charleschan "$OUT" 2>/dev/null
ls -lh "$OUT" 2>/dev/null
sha256sum "$OUT"/*.img 2>/dev/null | cut -c1-16,66-

step 6 "结束"
echo "ALL_STEPS_DONE @ $(ts)"
