#!/bin/bash
set -u
cd /c/Users/85254/WorkBuddy/2026-12-09-20-01-45
FB="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
ADB="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/adb.exe"

echo "=== 等 fastboot ==="
for i in $(seq 1 100); do
  out=$("$FB" devices 2>/dev/null | tr -d '\r')
  [ -n "$out" ] && { echo "OK($((i*3))s): $out"; break; }
  sleep 3
  [ "$i" = "100" ] && { echo "TIMEOUT"; exit 1; }
done

echo "=== RAM 启动 OrangeFox ==="
"$FB" boot ofox-lmi.img 2>&1

echo "=== 等 adb ==="
for i in $(seq 1 40); do
  out=$("$ADB" devices 2>/dev/null | tr -d '\r' | grep -v "^List" | head -2)
  [ -n "$out" ] && { echo "ADB($((i*3))s): $out"; break; }
  sleep 3
  [ "$i" = "40" ] && { echo "NO_ADB"; exit 2; }
done

$ADB shell 'echo booted >/dev/null' 2>&1

echo "=== 抓 pstore / last_kmsg ==="
mkdir -p crashlog
$ADB shell 'ls -la /sys/fs/pstore/ 2>&1' | tr -d '\r' | tee crashlog/pstore-ls.txt
for f in console-ramoops-0 console-ramoops dmesg-ramoops-0; do
  $ADB shell "cat /sys/fs/pstore/$f 2>/dev/null" | tr -d '\r' > "crashlog/$f.txt" 2>/dev/null
  echo "--- $f: $(wc -c < crashlog/$f.txt 2>/dev/null) bytes"
done
$ADB shell 'cat /proc/last_kmsg 2>/dev/null' | tr -d '\r' > crashlog/last_kmsg.txt
echo "--- last_kmsg: $(wc -c < crashlog/last_kmsg.txt) bytes"
$ADB shell 'cat /proc/cmdline' | tr -d '\r' > crashlog/recovery-cmdline.txt
$ADB shell 'ls /dev/block/by-name 2>/dev/null | head -30' | tr -d '\r' > crashlog/by-name.txt
echo ALL_CAPTURED
