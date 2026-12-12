#!/bin/bash
set -u
export HOME=/home/charleschan
WORK=/home/charleschan/.local/var/pmbootstrap
P=$WORK/cache_git/pmaports

echo "=== [1] 确认 UI 选项 (edge 分支是否存在 ui-none) ==="
ls -1d "$P"/main/postmarketos-ui-* 2>/dev/null | xargs -n1 basename 2>/dev/null | head -20
echo "--- 若 pmaports 缺失，先克隆 ---"

if [ ! -d "$P/.git" ]; then
    mkdir -p "$WORK/cache_git"
    rm -rf "$P"
    echo "=== [2] 克隆 pmaports (HTTP/1.1) ==="
    git -c http.version=HTTP/1.1 clone --depth=1 https://gitlab.nura.eco/nura/pmaports.git "$P" 2>&1 | tail -3
fi
echo "  pmaports: $(du -sh "$P" 2>/dev/null | cut -f1)"
git -C "$P" log --oneline -1 2>&1

echo
echo "=== [3] 重新放入设备包/内核包 ==="
SRC=/home/charleschan/k30repo/artifacts/wsl-pmaports
mkdir -p "$P/device/downstream"
cp -a "$SRC/device-xiaomi-lmi" "$P/device/downstream/" 2>/dev/null || echo "  device pkg already present"
cp -a "$SRC/linux-xiaomi-lmi" "$P/device/downstream/" 2>/dev/null || echo "  kernel pkg already present"
mkdir -p "$WORK/packages/aarch64"
cp -f /home/charleschan/k30repo/artifacts/lmi-p1/known-good-kernel/linux-xiaomi-lmi-4.19.325-r8-p1-known-good.apk \
      "$WORK/packages/aarch64/linux-xiaomi-lmi-4.19.325-r8.apk"
ls -1 "$WORK/packages/aarch64/"

echo
echo "=== [4] UI 包可用性 ==="
ls -1d "$P"/main/postmarketos-ui-* 2>/dev/null | xargs -n1 basename | head -20

echo
echo "=== [5] 环境变量中的代理 (pmbootstrap 会继承) ==="
echo "  https_proxy=$https_proxy"
