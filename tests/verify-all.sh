#!/bin/sh
# verify-all.sh —— 一键跑全部检查（在设备上运行）

D=$(dirname "$0")
cd "$D" || exit 1

TOTAL_FAIL=0

run() {
    name=$1; shift
    printf '\n\033[1m########## %s ##########\033[0m\n' "$name"
    sh "$@" 
    rc=$?
    [ "$rc" -ne 0 ] && TOTAL_FAIL=$((TOTAL_FAIL+1))
    return 0
}

printf '================================================\n'
printf '  lmi 无屏服务器 — 全面自检\n'
printf '  %s\n' "$(date '+%Y-%m-%d %H:%M:%S')"
printf '  boot_id: %s\n' "$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)"
printf '  kernel : %s\n' "$(cat /proc/version | cut -c1-60)"
printf '  uptime : %s\n' "$(uptime | sed 's/.*up //;s/,.*load.*//')"
printf '================================================\n'

run "WiFi 全链路" verify-wifi.sh
run "时间与路由" verify-time-route.sh
run "电池与供电" verify-battery.sh

# 功耗单独跑，因为它要采样 50 秒
printf '\n\033[1m########## 功耗采样 ##########\033[0m\n'
if [ "$(cat /sys/class/power_supply/usb/online 2>/dev/null)" = "1" ]; then
    printf 'USB 已连接，跳过功耗采样（会测到充电电流）\n'
else
    sh verify-power.sh 5 3
fi

printf '\n================================================\n'
if [ "$TOTAL_FAIL" -eq 0 ]; then
    printf '\033[32m  全部通过\033[0m\n'
else
    printf '\033[31m  %d 项检查失败\033[0m\n' "$TOTAL_FAIL"
fi
printf '================================================\n'
exit "$TOTAL_FAIL"
