#!/bin/bash
echo "--- ip route ---"
ip route | head -6
GW=$(ip route | awk '/^default/{print $3; exit}')
echo "gateway=$GW"
echo "--- resolv.conf ---"
head -5 /etc/resolv.conf
echo
echo "--- direct (proxy unset) ---"
for u in https://dl-cdn.alpinelinux.org/alpine/ https://github.com/ https://gitlab.com/ http://archive.ubuntu.com/ubuntu/; do
  code=$(env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY curl -s -o /dev/null -w '%{http_code}' -m 15 "$u" 2>/dev/null)
  echo "  direct ${code:-FAIL}  $u"
done
echo
echo "--- via proxy candidates ---"
HOSTIP=$(ip addr show eth0 | awk '/inet /{split($2,a,"/"); print a[1]}')
for p in "http://$GW:10808" "http://$HOSTIP:10808"; do
  code=$(curl -s -o /dev/null -w '%{http_code}' -m 12 -x "$p" https://github.com/ 2>/dev/null)
  echo "  proxy ${code:-FAIL}  $p"
done
echo
echo "--- Windows host reachable? ---"
ping -c1 -W1 "$GW" >/dev/null 2>&1 && echo "  ping $GW OK" || echo "  ping $GW FAIL"
