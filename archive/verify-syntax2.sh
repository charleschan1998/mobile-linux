#!/bin/bash
# 语法检查 .verify/init2.sh（新黑匣子 init）
set -u
D=/mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45/.verify
cd "$D" || exit 1

echo "=== 文件 ==="
wc -c init2.sh setup2.sh 2>/dev/null

echo "=== dash -n（POSIX sh）==="
if dash -n init2.sh 2>e1.txt; then echo "  OK   init2.sh"; else echo "  FAIL init2.sh"; cat e1.txt; fi

echo "=== busybox ash -n ==="
BB=$(command -v busybox || echo /usr/bin/busybox)
if [ -x "$BB" ]; then
    if "$BB" ash -n init2.sh 2>e2.txt; then echo "  OK   init2.sh (ash)"; else echo "  FAIL init2.sh (ash)"; cat e2.txt; fi
else
    echo "  (没有 busybox，跳过)"
fi

echo "=== 关键结构抽查 ==="
for pat in 'FRBLK=25600' 'S00 init alive' 'cp /.lmi-setup.sh' 'UDC 掉了，重绑' 'heartbeat' 'never_switch_root_placeholder'; do
    if grep -q "$pat" init2.sh 2>/dev/null; then echo "  有   $pat"; else echo "  无   $pat"; fi
done
echo "=== switch_root 出现次数（应为 0）==="
grep -c switch_root init2.sh 2>/dev/null || echo 0
