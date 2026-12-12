#!/bin/sh
# verify-battery.sh —— 电池保护与供电状态检查（在设备上运行）

BAT=/sys/class/power_supply/battery
rd() { cat "$BAT/$1" 2>/dev/null; }

cap=$(rd capacity); st=$(rd status); tmp=$(rd temp)
en=$(rd battery_charging_enabled)
cur=$(rd current_now); vol=$(rd voltage_now)
hc=$(rd health)

printf '=== 电池 ===\n'
printf '容量        : %s%%\n' "$cap"
printf '状态        : %s\n' "$st"
printf '健康        : %s\n' "$hc"
printf '温度        : %s (%.1f C)\n' "$tmp" "$(awk -v t="$tmp" 'BEGIN{printf "%.1f", t/10}')"
printf '电压        : %.2f V\n' "$(awk -v v="$vol" 'BEGIN{printf "%.2f", v/1e6}')"
printf '电流        : %.0f mA  (%s)\n' \
    "$(awk -v i="$cur" 'BEGIN{printf "%.0f", (i<0?-i:i)/1000}')" \
    "$(awk -v i="$cur" 'BEGIN{print (i>0?"放电":"充电")}')"

printf '\n=== 供电 ===\n'
u=$(cat /sys/class/power_supply/usb/online 2>/dev/null)
p=$(cat /sys/class/power_supply/pc_port/online 2>/dev/null)
printf 'usb/online  : %s\n' "$u"
printf 'pc_port     : %s\n' "$p"
case "$u$p" in
    11) printf '判断        : 接电脑（可传数据）\n' ;;
    10) printf '判断        : 纯充电器\n' ;;
    *)  printf '判断        : 未插电（电池供电）\n' ;;
esac

printf '\n=== 充电保护 ===\n'
printf 'charging_en : %s\n' "$en"
printf 'recharge_soc: %s (只读)\n' "$(rd recharge_soc)"
if [ -x /usr/local/bin/lmi-charge-guard ]; then
    printf '\n'
    /usr/local/bin/lmi-charge-guard status
else
    printf '\n[警告] lmi-charge-guard 未安装\n'
fi

printf '\n=== 告警 ===\n'
w=0
[ -n "$tmp" ] && [ "$tmp" -ge 420 ] 2>/dev/null && { printf '\033[31m[!] 电池温度 >= 42C\033[0m\n'; w=1; }
[ "$hc" != "Good" ] && { printf '\033[33m[!] 电池健康 = %s（非 Good）\033[0m\n' "$hc"; w=1; }
[ -n "$cap" ] && [ "$cap" -le 15 ] 2>/dev/null && { printf '\033[31m[!] 电量 <= 15%%\033[0m\n'; w=1; }
[ "$w" -eq 0 ] && printf '无异常\n'
