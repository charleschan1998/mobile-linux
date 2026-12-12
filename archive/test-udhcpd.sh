#!/bin/bash
# 验证 initramfs 的 busybox udhcpd 能否解析我们写的配置（接口不存在会报错，但配置错误会更早暴露）
set -u
V=/mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45/.verify
PREFIX=/tmp/musl-aarch64
Q="qemu-aarch64-static -L $PREFIX"

echo "=== 抽取 init 里的 udhcpd.conf ==="
sed -n "/cat > \/tmp\/udhcpd.conf <<'EOF'/,/^EOF$/p" "$V/init.sh" | sed '1d;$d' > /tmp/udhcpd-test.conf
echo "--- 配置内容 ---"
cat /tmp/udhcpd-test.conf
echo "--- 行数: $(wc -l < /tmp/udhcpd-test.conf) ---"

echo "=== 让 busybox udhcpd 解析它 ==="
rm -f /tmp/udhcpd-test.leases
timeout 5 $Q "$V/busybox-extras" udhcpd -f -l /tmp/udhcpd-test.leases /tmp/udhcpd-test.conf > /tmp/udhcpd-out.txt 2>&1
echo "  退出码 = $?"
echo "--- 输出 ---"
cat /tmp/udhcpd-out.txt | head -15

echo "=== 判断 ==="
if grep -qiE 'parse|syntax|bad|invalid|unknown' /tmp/udhcpd-out.txt; then
    echo "  !! 配置有语法问题"
elif grep -qiE 'interface|usb0|not found|no such' /tmp/udhcpd-out.txt; then
    echo "  OK  配置被接受，只是本机没有 usb0 接口（预期）"
elif [ -s /tmp/udhcpd-out.txt ]; then
    echo "  其他输出，人工看一眼"
else
    echo "  无输出（可能已进入服务循环，说明配置 OK）"
fi
