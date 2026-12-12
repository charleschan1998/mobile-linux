#!/usr/bin/env python3
"""修 /.lmi-setup.sh 的 usb0 默认路由：加 carrier 判断 + 清理死路由。

根因：拔掉 USB 后 usb0 仍存在但 DOWN，`ip route replace default dev usb0`
照样能加成功，且 metric 默认 0，压过 wlan0 的 310。
现象：WiFi 显示已连接、ping 网关通、ping 公网 100% 丢包，
      开机校时永远失败（时间停在 1970）。
"""
import sys

P = "/.lmi-setup.sh"

with open(P, encoding="utf-8") as f:
    s = f.read()

old = """# 出网：默认路由指向 USB 对端（Windows 主机 172.16.42.2）
if command -v ip >/dev/null 2>&1; then
    ip route replace default via 172.16.42.2 dev usb0 2>/dev/null && echo "[s] 默认路由 -> 172.16.42.2"
fi
"""
if old not in s:
    sys.exit("FAIL: 未找到旧路由块，中止")

new = """# ==== 出网路由 ====
#
# 坑（踩过，症状极具迷惑性）：
#   拔掉 USB 后 usb0 接口仍在，只是 DOWN。`ip route replace default ... dev usb0`
#   照样加得进去，而且 metric 默认 0，会压过 wlan0 的 metric 310。
#   于是整机流量全灌进一条死路由：
#       ping 网关 192.168.31.1  通   （同网段走直连路由，不经过 default）
#       ping 公网 223.5.5.5    100% 丢包
#       ip route get 223.5.5.5 → via 172.16.42.2 dev usb0 linkdown
#   表现为「WiFi 明明连上了却没网」，并且让开机校时永远失败（时间停在 1970）。
#
# 所以必须判断 carrier，不能只看接口是否存在。
# metric 100：插着 USB 时优先走有线（更快更稳），拔掉后自动回落 wlan0。
if command -v ip >/dev/null 2>&1; then
    if [ -e /sys/class/net/usb0 ] && [ "$(cat /sys/class/net/usb0/carrier 2>/dev/null)" = "1" ]; then
        ip route replace default via 172.16.42.2 dev usb0 metric 100 2>/dev/null \\
            && echo "[s] 默认路由 -> 172.16.42.2 (usb0, metric 100)"
    else
        echo "[s] usb0 无链路，跳过 USB 默认路由"
    fi

    # 清理上一次运行残留的、指向 down 接口的默认路由
    # （usb0 的 linkdown 路由就是这样活下来的）
    for _dev in $(ip route show default 2>/dev/null \\
                  | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}' | sort -u); do
        if [ "$(cat "/sys/class/net/$_dev/operstate" 2>/dev/null)" = "down" ]; then
            ip route del default dev "$_dev" 2>/dev/null \\
                && echo "[s] 清理死路由: default dev $_dev (operstate=down)"
        fi
    done
fi
"""

s = s.replace(old, new, 1)

with open(P, "w", encoding="utf-8") as f:
    f.write(s)

print("PATCHED")
