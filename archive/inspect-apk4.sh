#!/bin/bash
export HOME=/home/charleschan
A=/home/charleschan/k30repo/artifacts/lmi-p1/known-good-kernel
F=$(ls "$A"/*.apk | head -1)
APK=/home/charleschan/.local/var/pmbootstrap/apk.static
echo "=== tail of adbdump ==="
"$APK" adbdump "$F" 2>&1 | tail -30
echo "=== grep signature ==="
"$APK" adbdump "$F" 2>&1 | grep -iE "signature|sign-key|datahash" | head -10
