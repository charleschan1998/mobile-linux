#!/bin/bash
export HOME=/home/charleschan
APK=/home/charleschan/.local/var/pmbootstrap/apk.static
export https_proxy=http://127.0.0.1:10808 http_proxy=http://127.0.0.1:10808
R=/tmp/deproot
rm -rf $R; mkdir -p $R/etc/apk
cat > $R/etc/apk/repositories <<'EOF'
http://cdn.alpinelinux.org/edge/main
http://cdn.alpinelinux.org/edge/community
http://mirror.nura.eco/postmarketos/main
EOF
PKGS="alsa-utils bluez bluez-deprecated evtest iw kmscube libdrm-tests mesa-demos mesa-utils mkbootimg pd-mapper pd-mapper-openrc postmarketos-base postmarketos-base-downstream qrtr rmtfs seatd seatd-openrc tqftpserv weston weston-backend-drm devicepkg-dev openssh-server"
"$APK" --root $R --arch aarch64 --allow-untrusted --no-cache --initdb --no-interactive \
  add --simulate $PKGS 2>&1 | tail -40
echo "RC=$?"
