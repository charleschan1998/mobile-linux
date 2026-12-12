#!/bin/bash
set -u
echo "=== [1] 免密 sudo ==="
mkdir -p /etc/sudoers.d
printf 'charleschan ALL=(ALL) NOPASSWD: ALL\n' > /etc/sudoers.d/90-wsl-nopasswd
chmod 440 /etc/sudoers.d/90-wsl-nopasswd
ls -l /etc/sudoers.d/90-wsl-nopasswd
cat /etc/sudoers.d/90-wsl-nopasswd
visudo -c 2>&1 | tail -2

echo
echo "=== [2] 全局 git 强制 HTTP/1.1 ==="
git config --system http.version HTTP/1.1
echo "  system: $(git config --system http.version)"

echo
echo "=== [3] 验证 charleschan 可免密 sudo ==="
su - charleschan -c 'sudo -n true && echo "  SUDO_NOPASS=yes" || echo "  SUDO_NOPASS=no"'
