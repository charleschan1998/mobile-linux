#!/bin/bash
export HOME=/home/charleschan
A=/home/charleschan/k30repo/artifacts/lmi-p1/known-good-kernel
APK=/home/charleschan/.local/var/pmbootstrap/apk.static
T=/tmp/keytest
rm -rf $T; mkdir -p $T/keys
cp "$A"/lmi-p1-known-good-kernel.rsa.pub "$T"/keys/
echo "=== verify with keys-dir (author pubkey) ==="
"$APK" verify --keys-dir "$T"/keys "$A"/*.apk 2>&1 | head -5
echo "=== verify with default keys ==="
"$APK" verify "$A"/*.apk 2>&1 | head -5
echo "=== apk mkpkg / index support ==="
"$APK" --help 2>&1 | head -30
