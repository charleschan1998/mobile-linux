#!/bin/bash
echo "--- wsl.conf ---"
cat /etc/wsl.conf 2>/dev/null || echo "(no /etc/wsl.conf)"
echo
echo "--- 127.0.0.1:10808 from WSL ---"
curl -s -o /dev/null -w '  code=%{http_code}\n' -m 8 -x http://127.0.0.1:10808 https://github.com/ 2>&1
echo
echo "--- github 加速镜像 ---"
for p in https://ghfast.top/ https://gh-proxy.com/ https://ghproxy.net/; do
  code=$(curl -s -o /dev/null -w '%{http_code}' -m 15 -L "${p}https://raw.githubusercontent.com/jian45154/pmaports/master/README.md" 2>/dev/null)
  echo "  ${code:-FAIL}  ${p}"
done
echo
echo "--- gitlab 直连 clone 测试(浅) ---"
rm -rf /tmp/t1
timeout 40 git -c http.version=HTTP/1.1 clone --depth 1 -q https://gitlab.com/postmarketOS/pmbootstrap.git /tmp/t1 2>&1 | tail -3
[ -d /tmp/t1/.git ] && echo "  gitlab clone OK ($(du -sh /tmp/t1 2>/dev/null | cut -f1))" || echo "  gitlab clone FAIL"
echo
echo "--- alpine CDN 直连下载测试 ---"
curl -s -o /dev/null -w '  code=%{http_code} size=%{size_download}\n' -m 20 https://dl-cdn.alpinelinux.org/alpine/v3.20/releases/aarch64/alpine-minirootfs-3.20.3-aarch64.tar.gz -r 0-102400 2>&1
echo
echo "--- apt 源 ---"
grep -rhs '^URIs\|^deb ' /etc/apt/sources.list /etc/apt/sources.list.d/*.sources /etc/apt/sources.list.d/*.list 2>/dev/null | head -5
