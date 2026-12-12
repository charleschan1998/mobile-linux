#!/bin/sh
# verify-wifi.sh —— WiFi 全链路健康检查（在设备上运行）
#
# 逐层验证，第一个失败的地方就是问题所在。
# 用法： sudo sh verify-wifi.sh      （部分检查需要 root：debugfs / ping）
#
# 退出码：0 = 全部通过，N = 第 N 项失败

FAIL=0
N=0

ok()   { N=$((N+1)); printf '  [%2d] \033[32mPASS\033[0m %s\n' "$N" "$*"; }
bad()  { N=$((N+1)); printf '  [%2d] \033[31mFAIL\033[0m %s\n' "$N" "$*"; FAIL=$N; }
warn() { N=$((N+1)); printf '  [%2d] \033[33mWARN\033[0m %s\n' "$N" "$*"; }
hdr()  { printf '\n== %s ==\n' "$*"; }

IS_ROOT=0
[ "$(id -u)" = "0" ] && IS_ROOT=1

hdr "0. 运行环境"
printf '  用户: %s (uid=%s)  kernel: %s\n' "$(id -un)" "$(id -u)" "$(uname -r)"
if [ "$IS_ROOT" = "1" ]; then
    ok "以 root 运行（debugfs / ping 检查可用）"
else
    warn "非 root 运行：debugfs 与 ping 检查会跳过（/sys/kernel/debug 权限 drwx------）"
fi

hdr "1. 硬件枚举"
# 注意：本系统没有 lspci（busybox 环境），直接读 sysfs
pci_found=0
for d in /sys/bus/pci/devices/*; do
    [ -r "$d/vendor" ] || continue
    v=$(cat "$d/vendor" 2>/dev/null)
    if [ "$v" = "0x17cb" ]; then
        dv=$(cat "$d/device" 2>/dev/null)
        if [ "$dv" = "0x1101" ]; then
            pci_found=1
            ok "PCIe 枚举到 QCA6391 $(basename $d) [17cb:1101]"
        fi
    fi
done
[ "$pci_found" = "0" ] && bad "PCIe 未枚举到 17cb:1101"

if [ -c /dev/wlan ]; then
    ok "/dev/wlan 存在"
else
    bad "/dev/wlan 不存在（cnss2 未 probe）"
fi

hdr "2. 驱动就绪条件"
if mountpoint -q /sys/kernel/debug 2>/dev/null; then
    ok "debugfs 已挂载"
else
    bad "debugfs 未挂载（mount -t debugfs none /sys/kernel/debug）"
fi

if [ "$IS_ROOT" = "1" ]; then
    if [ -e /sys/kernel/debug/cnss/control_params ]; then
        q=$(grep -m1 '^quirks: 0x' /sys/kernel/debug/cnss/control_params 2>/dev/null | awk '{print $2}')
        case "$q" in
            0x1)  ok "quirks = 0x1（DAEMON_SUPPORT 已清，num_clients=1）" ;;
            "")   warn "control_params 存在但读不到 quirks 值" ;;
            *)    bad "quirks = $q，应为 0x1（否则 num_clients=2，FW_READY 不来）" ;;
        esac
    else
        bad "control_params 不存在（CONFIG_CNSS2_DEBUG 未开？）"
    fi
else
    warn "跳过 quirks 检查（需要 root）"
fi

nc=$(dmesg 2>/dev/null | grep -o 'num_clients: [0-9]*' | tail -1 | awk '{print $2}')
if [ "$nc" = "1" ]; then
    ok "num_clients = 1"
elif [ -n "$nc" ]; then
    bad "num_clients = $nc，应为 1"
else
    warn "dmesg 里没找到 num_clients（ring buffer 可能已冲掉，非致命）"
fi

fp=$(cat /sys/module/wlan/parameters/fwpath 2>/dev/null)
if [ "$fp" = "/lib/firmware" ]; then
    ok "fwpath = /lib/firmware"
else
    bad "fwpath = '${fp}'，应为 /lib/firmware"
fi

hdr "3. 固件文件"
# 本机实况（2026-12-12 实测）：
#   PID 1 = "/bin/busybox ash /init"，其 / 仍是 initramfs (tmpfs, mount id 1)
#   ext4 rootfs 挂在 /newroot，/init 脚本 chroot 进去跑服务
#   → ssh 登录后看到的 / 是 chroot 后的 rootfs（ext4），不是内核的根
#   → 内核 request_firmware 读的是 initramfs，即 /proc/1/root/lib/firmware
# 所以下面分别检查两处：initramfs（内核真正读的）和 rootfs（人看的副本）。
for f in \
    qca6390/amss20.bin \
    qca6390/bd_j11.elf \
    wlan/qca_cld/WCNSS_qcom_cfg.ini \
    wlan/qca_cld/wlan_mac.bin
do
    if [ "$IS_ROOT" = "1" ]; then
        if [ -f "/proc/1/root/lib/firmware/$f" ]; then
            ok "initramfs 有 $f"
        else
            bad "initramfs 缺 $f（内核会读不到！）"
        fi
    elif [ -f "/lib/firmware/$f" ]; then
        ok "rootfs 有 $f（非 root，无法验证 initramfs）"
    else
        bad "/lib/firmware/$f 不存在"
    fi
done

# rootfs 副本（双保险，便于查看；非内核读取路径）
if [ -f "/lib/firmware/wlan/qca_cld/wlan_mac.bin" ]; then
    ok "rootfs 副本 wlan_mac.bin 存在"
else
    warn "rootfs 无 wlan_mac.bin 副本（不影响运行，但不便查看）"
fi

# 固件是否真的被加载过（比"文件存在"更强的证据）
if dmesg 2>/dev/null | grep -qiE 'qca6390|fw_ready|firmware.*(loaded|download)'; then
    ok "dmesg 有固件加载记录"
else
    warn "dmesg 无固件加载记录（可能已被冲掉）"
fi

hdr "4. QMI 通道"
if pidof lmi-qrtr-ns >/dev/null 2>&1; then
    ok "lmi-qrtr-ns 运行中 (pid $(pidof lmi-qrtr-ns))"
else
    bad "lmi-qrtr-ns 未运行"
fi

hdr "5. 接口与关联"
if ip link show wlan0 >/dev/null 2>&1; then
    ok "wlan0 存在"
    st=$(ip link show wlan0 | head -1 | grep -o 'state [A-Z]*' | awk '{print $2}')
    case "$st" in
        UP|UNKNOWN) ok "wlan0 状态 $st" ;;
        *)          bad "wlan0 状态 $st（应为 UP/UNKNOWN）" ;;
    esac
else
    bad "wlan0 不存在"
fi

link=$(iw dev wlan0 link 2>/dev/null)
if echo "$link" | grep -q '^Connected to'; then
    ssid=$(echo "$link" | sed -n 's/.*SSID: //p')
    freq=$(echo "$link" | sed -n 's/.*freq: //p')
    sig=$(echo "$link"  | sed -n 's/.*signal: //p')
    rate=$(echo "$link" | sed -n 's/.*tx bitrate: //p' | cut -d' ' -f1)
    ok "已关联 SSID=$ssid freq=${freq}MHz signal=$sig rate=${rate}Mbit"
else
    bad "未关联（iw 说 Not connected）"
fi

hdr "6. 网络层"
ip4=$(ip -4 addr show wlan0 2>/dev/null | sed -n 's/.*inet \([0-9.]*\)\/.*/\1/p')
if [ -n "$ip4" ]; then
    ok "IPv4 = $ip4"
else
    bad "wlan0 没有 IPv4 地址"
fi

gw=$(ip route 2>/dev/null | awk '/^default/ && /wlan0/ {print $3; exit}')
if [ -n "$gw" ]; then
    ok "默认路由 via $gw dev wlan0"
else
    bad "没有 wlan0 的默认路由"
fi

# ping 需要 CAP_NET_RAW，普通用户会 "permission denied"
if [ -n "$gw" ]; then
    if [ "$IS_ROOT" = "1" ]; then
        if ping -c2 -W2 "$gw" >/dev/null 2>&1; then
            ok "能 ping 通网关 $gw"
        else
            bad "ping 不通网关 $gw"
        fi
    else
        warn "跳过网关 ping（需要 root）"
    fi
fi

if [ "$IS_ROOT" = "1" ] && ping -c2 -W3 223.5.5.5 >/dev/null 2>&1; then
    ok "能 ping 通公网 223.5.5.5"
elif [ "$IS_ROOT" = "1" ]; then
    warn "ping 不通公网（路由器可能没开外网，或 DNS 走了别的路）"
fi

# DNS 用 nslookup，不需要 raw socket
if nslookup baidu.com >/dev/null 2>&1; then
    ok "DNS 解析正常"
else
    bad "DNS 解析失败"
fi

hdr "7. MAC 固化"
mac=$(ip link show wlan0 2>/dev/null | grep -o 'link/ether [0-9a-f:]*' | awk '{print $2}')
if dmesg 2>/dev/null | grep -qi 'using MAC address from wlan_mac.bin'; then
    ok "MAC 来自 wlan_mac.bin: $mac"
elif [ -n "$mac" ]; then
    case "$mac" in
        02:00:00:*|00:00:00:*)
            bad "MAC = $mac 疑似随机生成（wlan_mac.bin 未生效）" ;;
        *)
            warn "MAC = $mac，dmesg 无 wlan_mac.bin 记录（可能已被冲掉）" ;;
    esac
else
    bad "读不到 MAC"
fi

hdr "8. 守护进程"
for p in wpa_supplicant lmi-wifi-watchdog; do
    if pidof "$p" >/dev/null 2>&1; then
        ok "$p 运行中 (pid $(pidof $p))"
    else
        bad "$p 未运行"
    fi
done

# ---- 汇总 ----
printf '\n========================================\n'
if [ "$FAIL" -eq 0 ]; then
    printf '  全部通过（%d 项）\n' "$N"
    exit 0
else
    printf '  第 %d 项失败（共 %d 项）\n' "$FAIL" "$N"
    printf '  排查指引见 docs/04-wifi.md §10\n'
    exit "$FAIL"
fi
