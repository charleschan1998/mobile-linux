#!/bin/bash
export HOME=/home/charleschan
export https_proxy=http://127.0.0.1:10808 http_proxy=http://127.0.0.1:10808
cd /tmp || exit 1
for U in \
 "https://gitlab.postmarketos.org/postmarketos/pmaports/-/raw/master/main/pd-mapper/APKBUILD" \
 "https://gitlab.postmarketos.org/postmarketos/pmaports/-/raw/master/community/pd-mapper/APKBUILD" \
 "https://gitlab.postmarketos.org/postmarketos/pmaports/-/raw/main/community/pd-mapper/APKBUILD" \
 "https://raw.githubusercontent.com/postmarketOS/pmaports/master/main/pd-mapper/APKBUILD" \
 "https://raw.githubusercontent.com/postmarketOS/pmaports/master/community/pd-mapper/APKBUILD" ; do
  code=$(curl -sSL --max-time 30 -w '%{http_code}' -o /tmp/pdm.APKBUILD "$U" 2>/dev/null)
  if [ "$code" = "200" ] && head -1 /tmp/pdm.APKBUILD | grep -qv "DOCTYPE"; then
    echo "### FOUND $U"
    cat /tmp/pdm.APKBUILD
    exit 0
  fi
  echo "miss($code) $U"
done
echo "ALL FAILED"
