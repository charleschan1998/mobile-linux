#!/bin/bash
# 看 pmOS rootfs 里 /usr/bin 到底有什么（busybox applet 符号链接是否已生成）
R=/home/charleschan/.local/var/pmbootstrap/chroot_rootfs_xiaomi-lmi

echo "=== /usr/bin 条目数 ==="
ls "$R/usr/bin" | wc -l
echo "=== /usr/bin 前 60 个 ==="
ls "$R/usr/bin" | head -60 | tr '\n' ' '
echo
echo "=== /usr/sbin 条目 ==="
ls "$R/usr/sbin" | tr '\n' ' '
echo
echo "=== 精确查这些是否作为文件/链接存在 ==="
for a in ash awk chmod chown mkdir rm cp mv ln id pidof killall cat ls grep sed sleep mount umount ssh-keygen dropbear sshd ip ifconfig; do
    hit=""
    for d in /usr/bin /usr/sbin /bin /sbin; do
        if [ -e "$R$d/$a" ] || [ -L "$R$d/$a" ]; then hit="$d/$a"; break; fi
    done
    if [ -n "$hit" ]; then printf '  OK  %-12s %s\n' "$a" "$hit"; else printf '  --  %-12s 缺失\n' "$a"; fi
done

echo "=== busybox 包里的 applet 链接来自哪里？看 /etc/busybox* ==="
ls "$R/etc/" | grep -i busybox | tr '\n' ' '; echo

echo "=== 是否 coreutils / busybox-extras 已装 ==="
ls "$R/usr/bin/" | grep -iE '^(coreutils|busybox)' | tr '\n' ' '; echo
echo "=== apk 数据库里的关键包 ==="
ls "$R/lib/apk/db/" 2>/dev/null | tr '\n' ' '; echo
