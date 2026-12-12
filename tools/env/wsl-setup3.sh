#!/bin/bash
set -u
export PATH="$HOME/.local/bin:$PATH"

rm -rf "$HOME/pmbootstrap"

echo "=== 探测新 GitLab 主机 ==="
for u in https://gitlab.postmarketos.org/ https://gitlab.com/; do
    code=$(env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY curl -s -o /dev/null -w '%{http_code}' -m 12 "$u" 2>/dev/null)
    echo "  direct ${code:-FAIL}  $u"
done

echo
echo "=== clone pmbootstrap (gitlab.postmarketos.org) ==="
URL=https://gitlab.postmarketos.org/postmarketOS/pmbootstrap.git
env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY \
    timeout 240 git clone --depth 1 -q "$URL" "$HOME/pmbootstrap" 2>&1 | tail -3
if [ ! -d "$HOME/pmbootstrap/pmb" ]; then
    echo "  direct failed, retry via proxy"
    rm -rf "$HOME/pmbootstrap"
    timeout 240 git -c http.proxy=http://127.0.0.1:10808 \
        clone --depth 1 -q "$URL" "$HOME/pmbootstrap" 2>&1 | tail -3
fi

cd "$HOME/pmbootstrap" || { echo "CLONE FAILED"; exit 1; }
echo "  size: $(du -sh . | cut -f1)"
echo "  head: $(git log --oneline -1)"
echo "  version: $(./pmbootstrap.py --version 2>&1 | head -2)"

echo
echo "=== init 支持的参数 ==="
./pmbootstrap.py init --help 2>&1 | head -45
