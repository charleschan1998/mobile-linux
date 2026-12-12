#!/bin/bash
# 用 rootfs 里的 musl 加载器跑 initramfs 的 busybox，检查 applet
set -u
W=/mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45
V=$W/.verify
MNT=/mnt/lmi-rtest
IMG=/tmp/lmi-rtest.img
PREFIX=/tmp/musl-aarch64

echo "=== 准备 musl 加载器 ==="
mkdir -p "$MNT"
mountpoint -q "$MNT" || mount -o loop,ro "$IMG" "$MNT" || { echo "挂载失败"; exit 1; }
mkdir -p "$PREFIX/lib" "$PREFIX/usr/lib"
cp -a "$MNT"/lib/ld-musl-aarch64.so.1 "$PREFIX/lib/" 2>/dev/null
for f in "$MNT"/lib/libc.musl-aarch64.so.1 "$MNT"/lib/libc.so "$MNT"/usr/lib/libc.musl-aarch64.so.1; do
    [ -e "$f" ] && cp -a "$f" "$PREFIX/lib/" 2>/dev/null
done
# busybox 可能还依赖别的库，把常见目录一起带上
for d in lib usr/lib; do
    if [ -d "$MNT/$d" ]; then
        find "$MNT/$d" -maxdepth 1 -name 'lib*.so*' -exec cp -a {} "$PREFIX/$d/" \; 2>/dev/null
    fi
done
ls -l "$PREFIX/lib" | head -5
umount "$MNT" 2>/dev/null

echo "=== 试跑 busybox ==="
qemu-aarch64-static -L "$PREFIX" "$V/busybox" --list > /tmp/bb-list.txt 2>/tmp/bb-err.txt
if [ -s /tmp/bb-list.txt ]; then
    echo "  OK，共 $(wc -l < /tmp/bb-list.txt) 个 applet"
else
    echo "  仍然失败："; head -5 /tmp/bb-err.txt
fi

echo "=== applet 齐备性 ==="
fail=0
need_main="ash sh chroot mount umount mountpoint mkdir ln echo sleep cat grep sed head cut basename ifconfig pidof blkid e2fsck sync"
for a in $need_main; do
    if grep -qx "$a" /tmp/bb-list.txt; then printf '  OK   %s\n' "$a"; else printf '  MISS %s\n' "$a"; fail=1; fi
done

echo "=== busybox-extras（telnetd / unudhcpd）==="
qemu-aarch64-static -L "$PREFIX" "$V/busybox-extras" --list > /tmp/be-list.txt 2>/dev/null
for a in telnetd unudhcpd; do
    if grep -qx "$a" /tmp/be-list.txt; then printf '  OK   %s\n' "$a"; else printf '  MISS %s\n' "$a"; fail=1; fi
done
echo "  extras 全部 applet: $(tr '\n' ' ' < /tmp/be-list.txt)"

echo "=== 结论 ==="
[ "$fail" = "0" ] && echo "  全部齐备" || echo "  !! 有缺失"
