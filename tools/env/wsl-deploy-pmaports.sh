#!/bin/bash
export HOME=/home/charleschan
set -e
git config --global http.version HTTP/1.1
echo "  http.version=$(git config --global http.version)"

CACHE=/home/charleschan/.local/var/pmbootstrap/cache_git
echo "  CACHE=[$CACHE]"
mkdir -p "$CACHE"
rm -rf "$CACHE/pmaports"

if [ -d /tmp/pmt/.git ]; then
    echo "  using pre-downloaded repo (/tmp/pmt)"
    mv /tmp/pmt "$CACHE/pmaports"
else
    echo "  cloning fresh with HTTP/1.1"
    timeout 600 git clone --depth 1 -q https://gitlab.nura.eco/nura/pmaports.git "$CACHE/pmaports"
fi

echo "  size: $(du -sh "$CACHE/pmaports" | cut -f1)"
echo "=== 顶层结构 ==="
ls -1 "$CACHE/pmaports" | head -12
echo "=== device/ 分类 ==="
ls -1 "$CACHE/pmaports/device" 2>/dev/null | head
echo "=== lmi 相关包 ==="
find "$CACHE/pmaports" -maxdepth 3 -iname "*xiaomi-lmi*" 2>/dev/null | head
echo "=== HEAD ==="
git -C "$CACHE/pmaports" log --oneline -1 2>&1
