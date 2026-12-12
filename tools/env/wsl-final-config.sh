#!/bin/bash
set -u
export HOME=/home/charleschan
cd /home/charleschan/pmbootstrap || exit 1

echo "=== [1] 写入最终配置 (ui=console) ==="
cat > "$HOME/.config/pmbootstrap_v3.cfg" <<'CFG'
[pmbootstrap]
auto_zap_misconfigured_chroots = yes
build_pkgs_on_install = False
device = xiaomi-lmi
extra_packages = openssh-server,vim,htop,iw,wpa_supplicant
hostname = lmi
is_default_channel = yes
locale = C.UTF-8
service_manager = openrc
timezone = Asia/Shanghai
ui = console
ui_extras = False
user = charleschan

[providers]

[mirrors]
CFG
cat "$HOME/.config/pmbootstrap_v3.cfg"

echo
echo "=== [2] status ==="
./pmbootstrap.py -y status 2>&1 | head -20

echo
echo "=== [3] install --help (确认参数) ==="
./pmbootstrap.py -y install --help 2>&1 | head -40
