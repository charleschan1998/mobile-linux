#!/bin/bash
export HOME=/home/charleschan
P=/home/charleschan/.local/var/pmbootstrap/cache_git/pmaports
SRC=/home/charleschan/k30repo/artifacts/wsl-pmaports
WORK=/home/charleschan/.local/var/pmbootstrap
set -e

echo "=== [1/4] 拷贝设备包与内核包到 device/downstream ==="
cp -a "$SRC/device-xiaomi-lmi" "$P/device/downstream/"
cp -a "$SRC/linux-xiaomi-lmi" "$P/device/downstream/"
ls -1d "$P/device/downstream/device-xiaomi-lmi" "$P/device/downstream/linux-xiaomi-lmi"

echo
echo "=== [2/4] 预编译内核放入本地包仓库 ==="
mkdir -p "$WORK/packages/aarch64"
cp -f "$SRC/../../artifacts/lmi-p1/known-good-kernel/linux-xiaomi-lmi-4.19.325-r8-p1-known-good.apk" \
      "$WORK/packages/aarch64/linux-xiaomi-lmi-4.19.325-r8.apk" 2>/dev/null || \
  cp -f /home/charleschan/k30repo/artifacts/lmi-p1/known-good-kernel/linux-xiaomi-lmi-4.19.325-r8-p1-known-good.apk \
      "$WORK/packages/aarch64/linux-xiaomi-lmi-4.19.325-r8.apk"
ls -lh "$WORK/packages/aarch64/"

echo
echo "=== [3/4] 写入 pmbootstrap 配置 ==="
mkdir -p "$HOME/.config"
cat > "$HOME/.config/pmbootstrap_v3.cfg" <<'CFG'
[pmbootstrap]
auto_zap_misconfigured_chroots = yes
build_pkgs_on_install = False
device = xiaomi-lmi
extra_packages = openssh-server,vim,htop,iw,wpa_supplicant,docker,openrc-settingsd
is_default_channel = False
timezone = Asia/Shanghai
ui = none
user = charleschan

[providers]

[mirrors]
CFG
cat "$HOME/.config/pmbootstrap_v3.cfg"

echo
echo "=== [4/4] pmbootstrap 状态检查 ==="
cd /home/charleschan/pmbootstrap
./pmbootstrap.py status 2>&1 | head -25
