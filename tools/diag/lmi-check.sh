#!/usr/bin/env bash
# lmi health check via TWRP (RAM-booted recovery)
# Read-only: this script only READS partitions, it never writes anything.
set -u

ADB="/c/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/adb.exe"
BYNAME="/dev/block/by-name"
OUTDIR="backup"
mkdir -p "$OUTDIR"

hr() { echo; echo "===== $* ====="; }

hr "0. adb devices"
"$ADB" devices -l

hr "1. is this really TWRP?"
"$ADB" shell 'getprop ro.twrp.version; getprop ro.product.device; getprop ro.build.version.release' 2>&1 | tr -d '\r'

hr "2. partition table (by-name)"
"$ADB" shell "ls -l $BYNAME" 2>&1 | tr -d '\r'

hr "3. block devices / storage size"
"$ADB" shell 'cat /proc/partitions' 2>&1 | tr -d '\r'

hr "4. UFS / storage subsystem health"
"$ADB" shell 'dmesg | grep -iE "ufs|scsi|mmc0|I/O error|timeout|fail" | tail -60' 2>&1 | tr -d '\r'

hr "5. battery"
"$ADB" shell 'for f in health status capacity cycle_count temp voltage_now charge_full charge_full_design current_now; do printf "%-20s = %s\n" "$f" "$(cat /sys/class/power_supply/battery/$f 2>/dev/null)"; done' 2>&1 | tr -d '\r'

hr "6. thermal zones"
"$ADB" shell 'for z in /sys/class/thermal/thermal_zone*; do printf "%-14s %-22s %s\n" "$(basename $z)" "$(cat $z/type 2>/dev/null)" "$(cat $z/temp 2>/dev/null)"; done' 2>&1 | tr -d '\r'

hr "7. memory"
"$ADB" shell 'cat /proc/meminfo | head -5' 2>&1 | tr -d '\r'

hr "8. backup: misc (BCB) + recovery"
for p in misc recovery; do
  echo "-- $p --"
  "$ADB" exec-out "dd if=$BYNAME/$p 2>/dev/null" > "$OUTDIR/$p.img" 2>/dev/null
  if [ -s "$OUTDIR/$p.img" ]; then
    ls -lh "$OUTDIR/$p.img"
    sha256sum "$OUTDIR/$p.img"
  else
    echo "FAILED or empty: $p"
  fi
done

hr "done"
echo "Backups in: $(pwd)/$OUTDIR"
