#!/usr/bin/env python3
"""就地修补 rootfs 里的 /.lmi-setup.sh：
1) 校时块 -> 调用 /usr/local/bin/lmi-timesync（校验年份，NTP 失败走 HTTP 兜底）
2) 在 rootfs setup done 之前插入 dockerd 自启
幂等：重复执行不会重复插入。
"""
import sys

SETUP = "/.lmi-setup.sh"
src = open(SETUP, encoding="utf-8").read()
orig = src

OLD_NTP = '''# 校时：设备无 RTC，开机时间会停在 1970，导致 npm/pip 报 CERT_NOT_YET_VALID
if command -v ntpd >/dev/null 2>&1; then
    if ntpd -q -p ntp.aliyun.com 2>/dev/null; then echo "[s] 时间已校准: $(date -u)"
    else echo "[s] 校时失败（不影响本地运行）"; fi
fi'''

NEW_NTP = '''# 校时：设备无 RTC，开机时间会停在 1970，导致 npm/pip 报 CERT_NOT_YET_VALID
# 旧实现直接信任 ntpd 退出码，实测返回 0 却不改时间；改为年份校验 + HTTP Date 兜底
if command -v lmi-timesync >/dev/null 2>&1; then
    lmi-timesync || echo "[s] 校时失败（不影响本地运行）"
fi'''

if OLD_NTP in src:
    src = src.replace(OLD_NTP, NEW_NTP)
    print("校时块: 已替换")
elif "lmi-timesync" in src:
    print("校时块: 已是新版，跳过")
else:
    print("校时块: !!! 未匹配，请人工检查")

DOCKER_BLOCK = '''
# Docker：OpenRC 在 chroot 环境里跑不起来（softlevel/sysfs 依赖链），直接起 dockerd
if command -v dockerd >/dev/null 2>&1 && ! pgrep -x dockerd >/dev/null 2>&1; then
    rm -f /var/run/docker.pid
    setsid dockerd >/var/log/dockerd.log 2>&1 < /dev/null &
    _n=0
    while [ $_n -lt 30 ]; do
        [ -S /var/run/docker.sock ] && break
        sleep 1
        _n=$((_n + 1))
    done
    if [ -S /var/run/docker.sock ]; then
        echo "[s] dockerd 就绪: $(docker version --format '{{.Server.Version}}' 2>/dev/null)"
    else
        echo "[s] dockerd 启动失败，见 /var/log/dockerd.log"
    fi
fi
'''

MARKER = 'echo "[s] rootfs setup done"'
if "dockerd" in src:
    print("docker 块: 已存在，跳过")
elif MARKER in src:
    src = src.replace(MARKER, DOCKER_BLOCK.strip("\n") + "\n\n" + MARKER, 1)
    print("docker 块: 已插入")
else:
    print("docker 块: !!! 找不到插入锚点")

if src != orig:
    open(SETUP, "w", encoding="utf-8").write(src)
    print(f"已写回 {SETUP}（{len(orig)} -> {len(src)} 字节）")
else:
    print("无改动")
