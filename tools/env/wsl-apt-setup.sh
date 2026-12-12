#!/bin/bash
# Runs as root inside: sudo -S bash wsl-apt-setup.sh
set -u
export DEBIAN_FRONTEND=noninteractive

echo "=== [1/3] apt-get update ==="
apt-get update -qq 2>&1 | tail -5
echo "update rc=$?"

echo "=== [2/3] install packages ==="
apt-get install -y --no-install-recommends \
    git python3 python3-pip python3-venv \
    qemu-user-static binfmt-support \
    build-essential ca-certificates curl unzip rsync \
    android-sdk-libsparse-utils 2>&1 | tail -12
echo "install rc=$?"

echo "=== [3/3] verify ==="
for c in git python3 pip3 qemu-aarch64-static binfmt-support simg2img rsync curl; do
    if command -v "$c" >/dev/null 2>&1; then echo "  OK   $c -> $(command -v $c)"; else echo "  MISS $c"; fi
done
echo "--- aarch64 binfmt ---"
if ls /proc/sys/fs/binfmt_misc/ 2>/dev/null | grep -qi aarch64; then
    echo "  OK   aarch64 binfmt registered: $(ls /proc/sys/fs/binfmt_misc/ | grep -i aarch64)"
    echo "  interp=$(cat /proc/sys/fs/binfmt_misc/qemu-aarch64 2>/dev/null | grep -i interpreter)"
else
    echo "  MISS aarch64 binfmt -- attempting enable"
    update-binfmts --enable qemu-aarch64 2>&1 | tail -2
    ls /proc/sys/fs/binfmt_misc/ | grep -i aarch64 || echo "  still missing"
fi
echo "--- python venv ---"
python3 -c 'import venv; print("  venv module OK")' 2>&1
