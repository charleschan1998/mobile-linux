#!/bin/sh
# lmi 校时：设备无 RTC，开机时间停在 1970。
#
# 三个必须记住的事实：
#  1. 1970 -> 2026 偏移约 56 年，远超 ntpd 的 panic 阈值，NTP 永远拒绝 step，
#     却仍然返回退出码 0 —— 所以"ntpd 成功"是假象。
#  2. initramfs chroot 进来的 PATH 是 /sbin:/usr/sbin:/bin:/usr/bin，不含 /usr/local/bin，
#     调用方必须用绝对路径。
#  3. 刚开机时 USB 网卡在 Windows 侧要重新枚举、WinNAT 绑定要几秒才稳，
#     所以必须「等路由 + 重试」，一次性请求必然失败。
#
# 策略：HTTP Date 头优先（明文，不受时钟影响），NTP 兜底。判据只有：年份 >= 2025。

ok() {
    _y=$(date +%Y 2>/dev/null)
    [ -n "$_y" ] && [ "$_y" -ge 2025 ] 2>/dev/null
}

if ok; then
    exit 0
fi

# 等默认路由就绪（最多 30 秒）
_n=0
while [ $_n -lt 10 ]; do
    ip route 2>/dev/null | grep -q 'default' && break
    sleep 3
    _n=$((_n + 1))
done

# HTTP Date 头，最多重试 6 轮（每轮约 6 秒上限）
_n=0
while [ $_n -lt 6 ]; do
    _T=$(python3 - <<'PY' 2>/dev/null
import socket, sys
try:
    from email.utils import parsedate_to_datetime
except Exception:
    sys.exit(1)

for host in ("223.5.5.5", "www.baidu.com"):
    try:
        s = socket.create_connection((host, 80), 3)
        s.settimeout(3)
        s.sendall(b"HEAD / HTTP/1.0\r\nHost: " + host.encode() + b"\r\n\r\n")
        buf = b""
        while b"\r\n\r\n" not in buf and len(buf) < 8192:
            chunk = s.recv(2048)
            if not chunk:
                break
            buf += chunk
        s.close()
        for line in buf.decode("latin1", "replace").split("\r\n"):
            if line.lower().startswith("date:"):
                dt = parsedate_to_datetime(line.split(":", 1)[1].strip())
                print(dt.strftime("%Y-%m-%d %H:%M:%S"))
                sys.exit(0)
    except Exception:
        continue
sys.exit(1)
PY
)
    if [ -n "$_T" ]; then
        date -u -s "$_T" >/dev/null 2>&1
        if ok; then
            echo "[s] HTTP 校时成功: $(date -u)"
            exit 0
        fi
    fi
    sleep 3
    _n=$((_n + 1))
done

# NTP 兜底（大偏移时通常无效，聊胜于无）
for _p in ntp.aliyun.com 223.5.5.5; do
    if command -v ntpd >/dev/null 2>&1; then
        ntpd -q -p "$_p" >/dev/null 2>&1
        if ok; then
            echo "[s] NTP 校时成功: $(date -u)"
            exit 0
        fi
    fi
done

echo "[s] 校时失败，时间仍为 $(date -u)"
exit 1
