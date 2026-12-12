#!/bin/sh
# verify-power.sh —— 功耗采样与报告（在设备上运行，需拔掉充电器）
#
# 用法：
#   sh verify-power.sh [采样次数] [间隔秒]
#   sh verify-power.sh 12 5      # 12 次，每次间隔 5 秒
#
# 注意：插着充电器时 current_now 反映的是充电电流，不是系统功耗。
#       要测系统功耗必须拔掉充电器。

N=${1:-10}
IV=${2:-5}
BAT=/sys/class/power_supply/battery

rd() { cat "$BAT/$1" 2>/dev/null; }

usb_on=$(cat /sys/class/power_supply/usb/online 2>/dev/null)
pc_on=$(cat /sys/class/power_supply/pc_port/online 2>/dev/null)

printf '=== 环境 ===\n'
printf 'capacity    : %s%%\n' "$(rd capacity)"
printf 'status      : %s\n' "$(rd status)"
printf 'temp        : %s (0.1C)\n' "$(rd temp)"
printf 'usb/online  : %s\n' "$usb_on"
printf 'pc_port     : %s\n' "$pc_on"

if [ "$usb_on" = "1" ]; then
    printf '\n\033[33m[警告] USB 已连接，测得的是充电电流，不是系统功耗。\033[0m\n'
    printf '\033[33m       请拔掉充电器后重新运行。\033[0m\n\n'
fi

printf '=== CPU 档位 ===\n'
for c in 0 4 7; do
    g=$(cat /sys/devices/system/cpu/cpu$c/cpufreq/scaling_governor 2>/dev/null)
    f=$(cat /sys/devices/system/cpu/cpu$c/cpufreq/scaling_cur_freq 2>/dev/null)
    m=$(cat /sys/devices/system/cpu/cpu$c/cpufreq/scaling_max_freq 2>/dev/null)
    printf 'cpu%-2s gov=%-12s cur=%-8s max=%s\n' "$c" "$g" "$f" "$m"
done

printf '\n=== 采样 %d 次，间隔 %ds ===\n' "$N" "$IV"
printf '%-10s %10s %10s %10s %8s\n' "时间" "电压(mV)" "电流(mA)" "功率(W)" "电量%"

i=0
sum=0
while [ "$i" -lt "$N" ]; do
    V=$(rd voltage_now)
    I=$(rd current_now)
    C=$(rd capacity)
    [ -z "$V" ] && { echo "读不到 voltage_now"; exit 1; }
    [ -z "$I" ] && { echo "读不到 current_now"; exit 1; }

    W=$(awk -v v="$V" -v i="$I" 'BEGIN{printf "%.3f", v*i/1e12}')
    mv=$(awk -v v="$V" 'BEGIN{printf "%.0f", v/1000}')
    ma=$(awk -v i="$I" 'BEGIN{printf "%.0f", i/1000}')

    printf '%-10s %10s %10s %10s %8s\n' "$(date +%T)" "$mv" "$ma" "$W" "$C"

    sum=$(awk -v s="$sum" -v w="$W" 'BEGIN{printf "%.4f", s+w}')
    i=$((i+1))
    [ "$i" -lt "$N" ] && sleep "$IV"
done

printf '\n=== 结果 ===\n'
awk -v s="$sum" -v n="$N" 'BEGIN{
    avg = s/n;
    printf "平均功耗 : %.3f W\n", avg;
    printf "日耗电   : %.1f Wh (%.2f 度/年)\n", avg*24, avg*24*365/1000;
}'

printf '\n=== 参考值（空闲）===\n'
printf '  perf     : 1.98 W\n'
printf '  balanced : 1.16 W\n'
printf '  eco      : 0.76 W   <- 当前默认\n'
