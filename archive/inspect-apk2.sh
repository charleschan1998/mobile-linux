#!/bin/bash
export HOME=/home/charleschan
A=/home/charleschan/k30repo/artifacts/lmi-p1/known-good-kernel
F=$(ls "$A"/*.apk | head -1)
echo "FILE=$F"
echo "=== magic ==="
od -An -tx1 -N4 "$F"
echo "=== tar list (auto) ==="
tar -tvf "$F" 2>&1 | head -5
echo "=== tar list zstd ==="
tar --zstd -tvf "$F" 2>&1 | head -5
echo "=== PKGINFO ==="
tar --zstd -xOf "$F" .PKGINFO 2>/dev/null | head -20
