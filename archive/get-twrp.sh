#!/usr/bin/env bash
# Robust resumable download of TWRP for lmi (128 MB) through a flaky proxy.
set -u
cd "$(dirname "$0")"

URL="https://master.dl.sourceforge.net/project/recovery-for-xiaomi-devices/lmi/twrp-3.7.1_12-v9.0_A15_FBEv2-lmi-skkk.img"
DEST="twrp-lmi.img"
TARGET=134217728   # 128 MiB

n=0
while [ $n -lt 40 ]; do
  n=$((n + 1))
  sz=$(stat -c%s "$DEST" 2>/dev/null || echo 0)
  if [ "$sz" -ge "$TARGET" ]; then
    echo "[done] size=$sz >= target"
    break
  fi
  echo "[try $n] have ${sz} bytes, resuming..."
  curl -L -C - --max-time 240 --connect-timeout 15 --retry 2 --retry-delay 2 \
       -o "$DEST" "$URL" 2>/dev/null
  rc=$?
  sz2=$(stat -c%s "$DEST" 2>/dev/null || echo 0)
  echo "        rc=$rc  size=$sz2"
  if [ "$rc" -eq 0 ] && [ "$sz2" -ge "$TARGET" ]; then
    echo "[done] complete"
    break
  fi
  sleep 3
done

echo "=== final ==="
ls -lh "$DEST"
echo "size_bytes=$(stat -c%s "$DEST" 2>/dev/null || echo 0)"
echo -n "magic="; head -c 8 "$DEST" 2>/dev/null; echo
