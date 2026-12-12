#!/bin/bash
set -u
export http_proxy= https_proxy= HTTP_PROXY= HTTPS_PROXY=
export PATH="$HOME/.local/bin:$PATH"

echo "=== 清理卡住的 git 进程 ==="
pkill -f 'jian45154/pmaports' 2>/dev/null && echo "  killed stale clone" || echo "  none"
rm -rf "$HOME/pmaports"

echo
echo "=== 克隆 pmbootstrap (GitLab 直连) ==="
if [ -d "$HOME/pmbootstrap/.git" ]; then
    echo "  already exists"
else
    timeout 180 git clone --depth 1 -q https://gitlab.com/postmarketOS/pmbootstrap.git "$HOME/pmbootstrap" 2>&1 | tail -3
fi
export PATH="$HOME/pmbootstrap:$PATH"
if command -v pmbootstrap >/dev/null 2>&1; then
    echo "  OK $(command -v pmbootstrap)"
    pmbootstrap --version 2>&1 | head -3
else
    echo "  FAIL: pmbootstrap not runnable"; exit 1
fi

echo
echo "=== 仓库自带的 pmaports 包定义 ==="
ls -1 "$HOME/k30repo/artifacts/wsl-pmaports/" 2>/dev/null
echo "  --- device-xiaomi-lmi 内容 ---"
ls -1 "$HOME/k30repo/artifacts/wsl-pmaports/device-xiaomi-lmi/" 2>/dev/null

echo
echo "=== pmbootstrap 版本能力 (init 参数) ==="
pmbootstrap init --help 2>&1 | head -40
