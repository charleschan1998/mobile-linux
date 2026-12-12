#!/bin/bash
export HOME=/home/charleschan
A=/home/charleschan/k30repo/artifacts/lmi-p1/known-good-kernel
F=$(ls "$A"/*.apk | head -1)
APK=/home/charleschan/.local/var/pmbootstrap/apk.static
echo "=== apk.static version ==="
"$APK" --version 2>&1
echo "=== adbdump (head) ==="
"$APK" adbdump "$F" 2>&1 | head -40
