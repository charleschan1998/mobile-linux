#!/bin/bash
export HOME=/home/charleschan
APK=/home/charleschan/.local/var/pmbootstrap/apk.static
R="--repository http://cdn.alpinelinux.org/edge/main --repository http://cdn.alpinelinux.org/edge/community --repository http://mirror.nura.eco/postmarketos/main"
export https_proxy=http://127.0.0.1:10808 http_proxy=http://127.0.0.1:10808
for p in alsa-utils bluez bluez-deprecated evtest iw kmscube libdrm-tests \
         mesa-demos mesa-utils mkbootimg pd-mapper pd-mapper-openrc \
         postmarketos-base postmarketos-base-downstream qrtr rmtfs \
         seatd seatd-openrc tqftpserv weston weston-backend-drm rmtfs \
         devicepkg-dev openssh-server; do
  out=$("$APK" search -x --arch aarch64 $R "$p" 2>/dev/null | grep -v "^$" | head -2)
  if [ -z "$out" ]; then
    echo "MISSING: $p"
  else
    echo "ok      : $p  ->  $(echo "$out" | tr '\n' ' ')"
  fi
done
