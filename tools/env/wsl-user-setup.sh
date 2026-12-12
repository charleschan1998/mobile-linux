#!/bin/bash
# Runs as charleschan (default WSL user). No sudo needed here.
set -u
export http_proxy=http://127.0.0.1:10808
export https_proxy=http://127.0.0.1:10808

echo "=== [1/4] pip install pmbootstrap ==="
pip3 install --user --break-system-packages -q pmbootstrap 2>&1 | tail -5
export PATH="$HOME/.local/bin:$PATH"
if command -v pmbootstrap >/dev/null 2>&1; then
    echo "  OK $(command -v pmbootstrap)"
    pmbootstrap --version 2>&1 | head -2
else
    echo "  pip failed, fallback to git clone"
    rm -rf "$HOME/pmbootstrap"
    git -c http.proxy="$http_proxy" clone --depth 1 -q https://gitlab.com/postmarketOS/pmbootstrap.git "$HOME/pmbootstrap" 2>&1 | tail -3
    export PATH="$HOME/pmbootstrap:$PATH"
    pmbootstrap --version 2>&1 | head -2
fi

echo
echo "=== [2/4] pmaports fork with device-xiaomi-lmi ==="
rm -rf "$HOME/pmaports"
git -c http.proxy="$http_proxy" clone --depth 1 -q https://github.com/jian45154/pmaports.git "$HOME/pmaports" 2>&1 | tail -5
if [ -d "$HOME/pmaports" ]; then
    echo "  cloned: $(du -sh $HOME/pmaports | cut -f1)"
    echo "  --- lmi related packages ---"
    find "$HOME/pmaports" -maxdepth 3 -iname '*lmi*' 2>/dev/null | head -20
    echo "  --- branches/tags head ---"
    git -C "$HOME/pmaports" log --oneline -1 2>&1
else
    echo "  CLONE FAILED (github blocked?)"
fi

echo
echo "=== [3/4] fallback: artifacts/wsl-pmaports inside k30pro repo ==="
if [ ! -d "$HOME/pmaports/device" ]; then
    rm -rf "$HOME/pmaports-src"
    git -c http.proxy="$http_proxy" clone --depth 1 -q https://github.com/jian45154/redmi-k30-pro-postmarketos.git "$HOME/pmaports-src" 2>&1 | tail -3
    [ -d "$HOME/pmaports-src" ] && find "$HOME/pmaports-src" -maxdepth 4 -iname '*lmi*' 2>/dev/null | head -20
fi

echo
echo "=== [4/4] environment summary ==="
echo "  user=$(whoami)  home=$HOME"
python3 -c 'import sys; print("  python", sys.version.split()[0])'
ls /proc/sys/fs/binfmt_misc/ | grep -i aarch64 && echo "  binfmt aarch64 OK"
