#!/bin/bash
export HOME=/home/charleschan
A=/home/charleschan/k30repo/artifacts/lmi-p1/known-good-kernel
ls -lh "$A"
echo "=== signature files inside apk ==="
for f in "$A"/*.apk; do
  echo "file: $f"
  # apk v2: first member is .SIGN.RSA.<keyname>.rsa.pub
  tar -tzf "$f" 2>/dev/null | head -8
done
echo "=== key name of pubkey artifact ==="
head -c 120 "$A"/*.rsa.pub
echo
