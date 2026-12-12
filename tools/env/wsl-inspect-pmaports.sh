#!/bin/bash
export HOME=/home/charleschan
P=/home/charleschan/.local/var/pmbootstrap/cache_git/pmaports
SRC=/home/charleschan/k30repo/artifacts/wsl-pmaports

echo "=== downstream 目录样本（前 15） ==="
ls -1 "$P/device/downstream" | head -15
echo
echo "=== downstream 下名称含 linux 的目录 ==="
ls -1 "$P/device/downstream" | grep -i '^linux' | head -10
echo
echo "=== 小米/高通相关 ==="
ls -1 "$P/device/downstream" | grep -iE 'xiaomi|qcom|oneplus|sm8250' | head -10
echo
echo "=== 源包 ==="
ls -1d "$SRC"/* 2>/dev/null
