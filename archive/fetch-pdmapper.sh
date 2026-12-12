#!/bin/bash
export HOME=/home/charleschan
export https_proxy=http://127.0.0.1:10808 http_proxy=http://127.0.0.1:10808
cd /tmp || exit 1
for U in \
 "https://gitlab.postmarketos.org/postmarketos/pmaports/-/raw/main/main/pd-mapper/APKBUILD" \
 "https://gitlab.postmarketos.org/postmarketos/pmaports/-/raw/master/main/pd-mapper/APKBUILD" ; do
  echo "### try $U"
  curl -sSL --max-time 40 -o pdm.APKBUILD "$U" && head -30 pdm.APKBUILD && echo "OK: $U" && break
done
