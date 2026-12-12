#!/bin/bash
export HOME=/home/charleschan
F=/tmp/idxcheck/r3/APKINDEX
[ -f "$F" ] || { echo "index missing"; exit 1; }
for p in boot-deploy postmarketos-mkinitfs postmarketos-initramfs postmarketos-base \
         postmarketos-base-downstream postmarketos-ui-console openssh openssh-server \
         mkbootimg devicepkg-dev devicepkg-utils postmarketos-mkinitfs-hook-debug-shell ; do
  n=$(grep -ac -- "$p" "$F" 2>/dev/null)
  printf "%-45s %s\n" "$p" "$n"
done
echo "=== total packages in nura repo ==="
grep -ac "^" "$F"
