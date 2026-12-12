#!/usr/bin/env python3
"""给 /.lmi-setup.sh 加日志重定向。

问题：脚本在 SSH 起来之前执行，stdout 继承自 PID 1（指向已损坏的屏幕），
所有 echo 直接丢失，/var/log/lmi-setup.log 根本不存在，开机问题无从排查。
"""
import sys

P = "/.lmi-setup.sh"

with open(P, encoding="utf-8") as f:
    s = f.read()

old = '''export PATH=/usr/sbin:/usr/bin:/sbin:/bin
PUB="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL0KQvhiOJgwYGOilFAnF+2jdj5n2tWNpMSpSQc6qLxa lmi-workbuddy"

echo "[s] rootfs setup start"
'''
if old not in s:
    sys.exit("FAIL: 未找到脚本头部，中止")

new = '''export PATH=/usr/sbin:/usr/bin:/sbin:/bin
PUB="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL0KQvhiOJgwYGOilFAnF+2jdj5n2tWNpMSpSQc6qLxa lmi-workbuddy"

# ==== 日志重定向（必须放在任何输出之前）====
# 本脚本在 SSH 起来之前执行，stdout 继承自 PID 1，而 PID 1 的 stdout
# 指向已损坏的屏幕。原来所有 echo 都直接丢掉，/var/log/lmi-setup.log
# 压根不存在，开机流程等于黑盒。
#
# 时间戳说明：此时 RTC 还没校时（PM8150 RTC 无备电，开机读出来是 1970），
# 所以用 boot_id + uptime 做索引，比错误的时间戳可靠得多。
SETUP_LOG=/var/log/lmi-setup.log
if [ -f "$SETUP_LOG" ] && [ "$(wc -c <"$SETUP_LOG" 2>/dev/null || echo 0)" -gt 1048576 ]; then
    mv "$SETUP_LOG" "$SETUP_LOG.old" 2>/dev/null
fi
exec >>"$SETUP_LOG" 2>&1 || true
echo "======== boot $(cut -c1-8 /proc/sys/kernel/random/boot_id) uptime=$(cut -d. -f1 /proc/uptime)s ========"

echo "[s] rootfs setup start"
'''

s = s.replace(old, new, 1)

with open(P, "w", encoding="utf-8") as f:
    f.write(s)

print("PATCHED")
