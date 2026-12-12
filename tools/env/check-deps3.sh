#!/bin/bash
export HOME=/home/charleschan
export https_proxy=http://127.0.0.1:10808 http_proxy=http://127.0.0.1:10808
W=/tmp/idxcheck
rm -rf $W; mkdir -p $W
cd $W || exit 1
i=0
for u in \
  http://cdn.alpinelinux.org/edge/main/aarch64/APKINDEX.tar.gz \
  http://cdn.alpinelinux.org/edge/community/aarch64/APKINDEX.tar.gz \
  http://mirror.nura.eco/postmarketos/main/aarch64/APKINDEX.tar.gz ; do
  i=$((i+1))
  curl -sSL --retry 3 -o idx$i.tar.gz "$u" || echo "DOWNLOAD FAIL $u"
  mkdir -p r$i
  tar -xzf idx$i.tar.gz -C r$i APKINDEX 2>/dev/null
  echo "repo$i $u : $(ls -l r$i/APKINDEX 2>/dev/null | awk '{print $5}') bytes"
done
PKGS="alsa-utils bluez bluez-deprecated evtest iw kmscube libdrm-tests mesa-demos mesa-utils mkbootimg pd-mapper pd-mapper-openrc postmarketos-base postmarketos-base-downstream qrtr rmtfs seatd seatd-openrc tqftpserv weston weston-backend-drm devicepkg-dev openssh-server linux-xiaomi-lmi"
for p in $PKGS; do
  found=""
  for i in 1 2 3; do
    if [ -f r$i/APKINDEX ] && grep -qaE "(^|[^a-z0-9_-])$p([^a-z0-9_-]|$)" r$i/APKINDEX; then found="$found repo$i"; fi
  done
  if [ -z "$found" ]; then echo "MISSING $p"; else echo "ok      $p ->$found"; fi
done
