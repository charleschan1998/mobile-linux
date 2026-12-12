#!/bin/bash
# One-shot pmbootstrap environment setup for WSL Ubuntu 24.04
# Target device: xiaomi-lmi (Redmi K30 Pro), UI: none (headless console)
set -u

step() { printf '\n\033[1;36m==== %s ====\033[0m\n' "$1"; }

step "1/5 apt dependencies"
export DEBIAN_FRONTEND=noninteractive
sudo apt-get update -qq
sudo apt-get install -y --no-install-recommends \
    git python3 python3-pip python3-venv \
    qemu-user-static binfmt-support \
    build-essential ca-certificates curl unzip \
    android-sdk-libsparse-utils android-sdk-platform-tools-common

step "2/5 binfmt registration (aarch64) - critical for ARM chroot"
sudo systemctl restart systemd-binfmt 2>/dev/null || true
ls /proc/sys/fs/binfmt_misc/ 2>/dev/null | grep -i aarch64 || \
    echo "WARN: no aarch64 binfmt entry (may need: sudo update-binfmts --enable qemu-aarch64)"

step "3/5 install pmbootstrap"
if ! command -v pmbootstrap >/dev/null 2>&1; then
    if pip3 install --user --break-system-packages pmbootstrap >/dev/null 2>&1; then
        export PATH="$HOME/.local/bin:$PATH"
        echo "installed via pip: $(command -v pmbootstrap)"
    else
        git clone --depth 1 https://gitlab.com/postmarketOS/pmbootstrap.git "$HOME/pmbootstrap"
        export PATH="$HOME/pmbootstrap:$PATH"
        echo "installed via git clone"
    fi
else
    echo "already installed: $(command -v pmbootstrap)"
fi
pmbootstrap --version

step "4/5 fetch pmaports fork that carries device-xiaomi-lmi"
if [ ! -d "$HOME/pmaports" ]; then
    git clone --depth 1 https://github.com/jian45154/pmaports "$HOME/pmaports" || \
        echo "WARN: pmaports clone failed, network issue"
fi
ls "$HOME/pmaports/device/" 2>/dev/null | grep -i lmi || \
    echo "NOTE: check which branch/section holds device-xiaomi-lmi"

step "5/5 done - next: pmbootstrap init (interactive, choose xiaomi-lmi / none)"
echo
echo "Run manually:"
echo "  export PATH=\$HOME/.local/bin:\$PATH"
echo "  pmbootstrap --aports=\$HOME/pmaports init"
