#!/bin/bash
# 语法检查：把 .verify 里的三段脚本过 dash 和 ash
cd /mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45/.verify || exit 1

rc=0
for f in init.sh setup.sh locald.sh; do
    if [ ! -f "$f" ]; then echo "  缺失 $f"; rc=1; continue; fi
    if dash -n "$f" 2>/tmp/e1; then
        echo "  OK   $f  (dash)"
    else
        echo "  FAIL $f  (dash)"; cat /tmp/e1; rc=1
    fi
    if busybox ash -n "$f" 2>/tmp/e2; then
        echo "  OK   $f  (busybox ash)"
    else
        echo "  FAIL $f  (busybox ash)"; cat /tmp/e2; rc=1
    fi
done
exit $rc
