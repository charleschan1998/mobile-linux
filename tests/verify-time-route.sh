#!/bin/sh
# verify-time-route.sh —— 时间与路由检查（在设备上以 root 运行）
#
# 检查两个曾经长期潜伏、且互相掩盖的故障：
#   1) RTC 无备电导致时间停在 1970 -> TLS 全挂
#   2) usb0 linkdown 死路由抢走 default -> WiFi 连上却没网
#
# 这两个都「看起来正常」：ping 网关通、iw 显示已连接，
# 只有主动检查年份和 ip route get 才能发现。

PASS=0
FAIL=0
WARN=0

ok()   { PASS=$((PASS+1)); printf '  \033[32m✓\033[0m %s\n' "$*"; }
bad()  { FAIL=$((FAIL+1)); printf '  \033[31m✗\033[0m %s\n' "$*"; }
warn() { WARN=$((WARN+1)); printf '  \033[33m!\033[0m %s\n' "$*"; }
hdr()  { printf '\n\033[1m--- %s ---\033[0m\n' "$*"; }

# root 检查：读 debugfs / 改路由都需要
if [ "$(id -u)" -ne 0 ]; then
    printf '\033[33m警告：非 root 运行，部分检查会失败（建议 sudo sh %s）\033[0m\n' "$0"
fi

hdr "1. 系统时间"

_y=$(date +%Y 2>/dev/null)
if [ -n "$_y" ] && [ "$_y" -ge 2025 ] 2>/dev/null; then
    ok "年份正确：$(date '+%F %T %Z')"
else
    bad "年份为 $_y（应为 2025+）—— 校时没成功，TLS/git/apt 会全部失败"
    warn "查 /var/log/lmi-timesync-boot.log，确认 WiFi 是否在 120s 内就绪"
fi

# RTC 无备电是硬件事实，不是故障，只做提示
_rtc=$(hwclock -r 2>/dev/null | cut -c1-19)
if [ -n "$_rtc" ]; then
    case "$_rtc" in
        1970*) warn "RTC 读出 $_rtc（无备电，正常现象；靠联网校时）" ;;
        *)     ok "RTC 读出 $_rtc" ;;
    esac
else
    warn "读不到 RTC"
fi

hdr "2. 默认路由"

ip route show default 2>/dev/null | grep -q . || bad "没有任何默认路由"
ip route show default 2>/dev/null | while read -r line; do
    printf '    %s\n' "$line"
done

# 核心检查：默认路由不能指向 down 的接口
_dead=0
for _d in $(ip route show default 2>/dev/null \
            | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}' | sort -u); do
    _st=$(cat "/sys/class/net/$_d/operstate" 2>/dev/null)
    if [ "$_st" = "down" ]; then
        bad "默认路由指向 $_d，但该接口 operstate=down（死路由，出网必断）"
        _dead=$((_dead+1))
    else
        ok "默认路由接口 $_d 状态 $_st"
    fi
done
[ "$_dead" -eq 0 ] && [ "$(ip route show default | wc -l)" -gt 0 ] && \
    ok "没有指向 down 接口的默认路由"

hdr "3. 出网路径"

# ip route get 是最关键的一步：ping 网关通不能证明网络正常
if ip route get 223.5.5.5 >/dev/null 2>&1; then
    _rt=$(ip route get 223.5.5.5 2>/dev/null | head -1)
    printf '    %s\n' "$_rt"
    case "$_rt" in
        *"dev wlan0"*) ok "公网流量走 wlan0" ;;
        *"dev usb0"*)  bad "公网流量走 usb0（拔线后这是死路）" ;;
        *)             warn "公网流量走的不是 wlan0：$_rt" ;;
    esac
else
    bad "ip route get 223.5.5.5 失败（无路由）"
fi

if ping -c1 -W3 223.5.5.5 >/dev/null 2>&1; then
    ok "ping 公网 223.5.5.5 通"
else
    bad "ping 公网 223.5.5.5 不通（网关通不代表公网通，务必看上面 route get）"
fi

if nslookup github.com >/dev/null 2>&1; then
    ok "DNS 解析正常（github.com）"
else
    warn "DNS 解析失败（可能是 DNS 或出网问题）"
fi

hdr "4. 守护进程"

for n in lmi-charge-guard lmi-wifi-watchdog lmi-qrtr-ns; do
    _p=$(ps w 2>/dev/null | awk -v p="$n" 'index($0,p)>0 && !/awk/ {print $1}' | head -1)
    if [ -n "$_p" ]; then
        ok "$n 在运行 (pid $_p)"
    else
        bad "$n 没在运行"
    fi
done

hdr "5. 开机日志"

if [ -f /var/log/lmi-setup.log ]; then
    _b=$(head -1 /var/log/lmi-setup.log | grep -o 'boot [0-9a-f]*')
    ok "/var/log/lmi-setup.log 存在（最近一次: $_b）"
    if grep -q "usb0 无链路" /var/log/lmi-setup.log 2>/dev/null; then
        ok "路由判断生效（日志有「usb0 无链路，跳过」）"
    fi
else
    bad "/var/log/lmi-setup.log 不存在（setup.sh 输出被丢弃，见 TROUBLESHOOTING G3）"
fi

printf '\n  通过 %d / 失败 %d / 警告 %d\n' "$PASS" "$FAIL" "$WARN"
[ "$FAIL" -eq 0 ] || exit 1
exit 0
