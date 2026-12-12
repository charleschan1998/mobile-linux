#!/usr/bin/env python3
"""把 /.lmi-setup.sh 里的同步校时调用改成 WiFi 之后的后台调用。

原问题：注释写着「放在最后」，实际却排在 QRTR/WiFi 之前，
那时网络没通，必然失败，还同步阻塞 60s+。
"""
import sys

P = "/.lmi-setup.sh"

with open(P, encoding="utf-8") as f:
    s = f.read()

old_ts = """# ==== 校时（放在最后：开机初网络未就绪，早跑必失败）====
if [ -x /usr/local/bin/lmi-timesync ]; then
    /usr/local/bin/lmi-timesync || echo "[s] 校时失败（不影响本地运行）"
fi

"""
if old_ts not in s:
    sys.exit("FAIL: 未找到旧校时块，可能已改过，中止")
s = s.replace(old_ts, "", 1)

anchor = "# ==== CPU 省电策略 ===="
if anchor not in s:
    sys.exit("FAIL: 未找到 CPU 段锚点，中止")

new_block = """# ==== 联网校时（后台，排在 WiFi 之后）====
# 本机无 RTC 电池，/dev/rtc0 每次开机都读出 1970，唯一出路是联网校时。
# 不能同步调用：lmi-timesync 内部要等路由 30s + 重试 6 轮，最坏 60s+，
# 会把后面的启动全拖住；而且执行到这一行时 WiFi 才刚被拉起来，还没通。
if [ -x /usr/local/bin/lmi-timesync-boot ]; then
    setsid /usr/local/bin/lmi-timesync-boot >/dev/null 2>&1 < /dev/null &
    echo "[s] lmi-timesync-boot 已在后台启动"
fi

""" + anchor

s = s.replace(anchor, new_block, 1)

with open(P, "w", encoding="utf-8") as f:
    f.write(s)

print("PATCHED")
