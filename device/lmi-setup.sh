#!/bin/sh
# lmi rootfs 自愈配置（由 boot-safe.img 的 init 写入并执行）
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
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

# 1) 修 fstab：/boot 指向的 UUID 在 lmi 上不存在，留着会让 openrc 的 mount 卡住
if grep -qE '^[^#].*[[:space:]]/boot[[:space:]]' /etc/fstab 2>/dev/null; then
    sed -i -E 's|^([^#].*[[:space:]]/boot[[:space:]].*)$|#\1|' /etc/fstab
    echo "[s] fstab: /boot 行已注释"
else
    echo "[s] fstab: /boot 无需处理"
fi

# 2) authorized_keys（root + charleschan）
addkey() {
    u="$1"; home="$2"; uid="$3"; gid="$4"
    [ -n "$home" ] || return 0
    [ -d "$home" ] || mkdir -p "$home"
    mkdir -p "$home/.ssh"
    chmod 700 "$home/.ssh"
    touch "$home/.ssh/authorized_keys"
    grep -qF "$PUB" "$home/.ssh/authorized_keys" 2>/dev/null || echo "$PUB" >> "$home/.ssh/authorized_keys"
    chmod 600 "$home/.ssh/authorized_keys"
    chown -R "$uid:$gid" "$home/.ssh" 2>/dev/null
    echo "[s] authorized_keys -> $u"
}
addkey root /root 0 0
CH=$(awk -F: '$1=="charleschan"{print $6}' /etc/passwd)
[ -n "$CH" ] && addkey charleschan "$CH" 10000 10000

# 3) usb0 固定地址（172.16.42.1 给手机，172.16.42.2 给电脑）
mkdir -p /etc/conf.d
printf '%s\n' 'unudhcpd_opts="-i usb0 -s 172.16.42.1 -c 172.16.42.2"' > /etc/conf.d/unudhcpd.usb0
echo "[s] /etc/conf.d/unudhcpd.usb0 已写"

# 4) 让 NetworkManager 别接管 usb0（接管会把地址冲掉）
mkdir -p /etc/NetworkManager/conf.d
printf '%s\n' '[keyfile]' 'unmanaged-devices=interface-name:usb0' > /etc/NetworkManager/conf.d/99-ignore-usb0.conf
echo "[s] NetworkManager 忽略 usb0 已写"

# 5) 开机自愈脚本（local 服务在 default 运行级里，会被执行）
mkdir -p /etc/local.d
cat > /etc/local.d/lmi-usbnet.start <<'EOS'
#!/bin/sh
# 无屏 USB 网络自愈：usb0 不在就重建 gadget，地址丢了就补，telnetd 挂了就拉
sleep 3
G=/sys/kernel/config/usb_gadget/lmi
if [ ! -e /sys/class/net/usb0 ] && [ -d /sys/kernel/config/usb_gadget ]; then
    mkdir -p "$G"
    echo 0x0525 > "$G/idVendor" 2>/dev/null
    echo 0xa4a2 > "$G/idProduct" 2>/dev/null
    echo 0x0100 > "$G/bcdDevice" 2>/dev/null
    echo 0x0200 > "$G/bcdUSB" 2>/dev/null
    mkdir -p "$G/strings/0x409"
    echo lmi0001 > "$G/strings/0x409/serialnumber"
    echo lmi > "$G/strings/0x409/manufacturer"
    echo lmi > "$G/strings/0x409/product"
    mkdir -p "$G/configs/c.1/strings/0x409"
    echo usb > "$G/configs/c.1/strings/0x409/configuration"
    mkdir -p "$G/functions/acm.GS0" "$G/functions/rndis.usb0"
    ln -sf "$G/functions/acm.GS0" "$G/configs/c.1/" 2>/dev/null
    ln -sf "$G/functions/rndis.usb0" "$G/configs/c.1/" 2>/dev/null
    for u in /sys/class/udc/*; do
        [ -e "$u" ] || continue
        echo "$(basename "$u")" > "$G/UDC" 2>/dev/null
        break
    done
    sleep 1
fi
ip addr add 172.16.42.1/24 dev usb0 2>/dev/null
ip link set usb0 up 2>/dev/null

# DHCP：rootfs 里有 unudhcpd（pmOS 自带），没有就退回 busybox 的 udhcpd
if command -v unudhcpd >/dev/null 2>&1; then
    ( while :; do unudhcpd -i usb0 -s 172.16.42.1 -c 172.16.42.2 2>/dev/null; sleep 2; done ) &
else
    cat > /tmp/udhcpd.conf <<'EOU'
start 172.16.42.2
end 172.16.42.2
interface usb0
max_leases 1
lease_file /tmp/udhcpd.leases
opt subnet 255.255.255.0
# opt router 已移除：不下发默认网关，避免抢占 PC 的 WLAN 出口
# opt dns 已移除：PC 使用自身网络的 DNS
opt lease 86400
EOU
    touch /tmp/udhcpd.leases
    ( while :; do udhcpd -f /tmp/udhcpd.conf 2>/dev/null; sleep 2; done ) &
fi
( while :; do telnetd -l /bin/sh 2>/dev/null; sleep 2; done ) &
exit 0
EOS
chmod 755 /etc/local.d/lmi-usbnet.start
echo "[s] /etc/local.d/lmi-usbnet.start 已写"

# 6) dropbear host key（openrc 服务启动时本来也会生成，这里先备好省一次等待）
mkdir -p /etc/dropbear /run
if [ -x /usr/bin/dropbearkey ] && [ ! -f /etc/dropbear/dropbear_ed25519_host_key ]; then
    dropbearkey -t ed25519 -f /etc/dropbear/dropbear_ed25519_host_key >/dev/null 2>&1 \
        && echo "[s] dropbear host key 已生成"
fi

# 7) 立刻起 dropbear :22（-R 允许 host key 缺失时临时生成）
if [ -x /usr/sbin/dropbear ]; then
    pkill -x dropbear 2>/dev/null
    /usr/sbin/dropbear -R -p 22 -P /run/dropbear.pid 2>&1 | tail -3
    sleep 1
    if pidof dropbear >/dev/null 2>&1; then echo "[s] dropbear OK :22"
    else echo "[s] dropbear 起不来"; fi
else
    echo "[s] 没有 dropbear"
fi

# 8) openssh 备用 :2222（失败不影响 dropbear）
if [ -x /usr/sbin/sshd ]; then
    mkdir -p /run/sshd
    [ -f /etc/ssh/ssh_host_ed25519_key ] || ssh-keygen -A >/dev/null 2>&1
    /usr/sbin/sshd -p 2222 2>&1 | tail -3
    sleep 1
    if pidof sshd >/dev/null 2>&1; then echo "[s] sshd OK :2222"
    else echo "[s] sshd 未起（不影响 dropbear）"; fi
fi

# ==== 出网路由 ====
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
        ip route replace default via 172.16.42.2 dev usb0 metric 100 2>/dev/null \
            && echo "[s] 默认路由 -> 172.16.42.2 (usb0, metric 100)"
    else
        echo "[s] usb0 无链路，跳过 USB 默认路由"
    fi

    # 清理上一次运行残留的、指向 down 接口的默认路由
    # （usb0 的 linkdown 路由就是这样活下来的）
    for _dev in $(ip route show default 2>/dev/null \
                  | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}' | sort -u); do
        if [ "$(cat "/sys/class/net/$_dev/operstate" 2>/dev/null)" = "down" ]; then
            ip route del default dev "$_dev" 2>/dev/null \
                && echo "[s] 清理死路由: default dev $_dev (operstate=down)"
        fi
    done
fi
if [ ! -s /etc/resolv.conf ] || ! grep -q nameserver /etc/resolv.conf 2>/dev/null; then
    printf 'nameserver 223.5.5.5
nameserver 119.29.29.29
' > /etc/resolv.conf
    echo "[s] resolv.conf 已写入"
fi

# 回环接口（initramfs 默认没拉起 lo，Node/Python 访问 127.0.0.1 会超时）
ip link set lo up 2>/dev/null && echo "[s] lo 已拉起"

# cgroup v1 挂载（docker/runc 必需；initramfs 的 init 不做这件事）
if ! grep -qs 'cgroup_root' /proc/mounts; then
    mkdir -p /sys/fs/cgroup
    mount -t tmpfs -o mode=755 cgroup_root /sys/fs/cgroup 2>/dev/null
    for _s in cpuset cpu cpuacct blkio memory devices freezer pids net_cls net_prio perf_event; do
        mkdir -p "/sys/fs/cgroup/$_s"
        mount -t cgroup -o "$_s" cgroup "/sys/fs/cgroup/$_s" 2>/dev/null
    done
    echo "[s] cgroup v1 已挂载: $(ls /sys/fs/cgroup | tr '\n' ' ')"
fi
# 容器互通需要转发
if [ -w /proc/sys/net/ipv4/ip_forward ]; then echo 1 > /proc/sys/net/ipv4/ip_forward; fi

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

# ==== QRTR 名称服务 ====
# QCA6390 固件的 QMI 通道依赖它；没有它 cnss 会卡在 "Timeout waiting for FW ready"
if ! pgrep -f lmi-qrtr-ns >/dev/null 2>&1; then
    setsid /usr/bin/lmi-qrtr-ns >/var/log/lmi-qrtr-ns.log 2>&1 < /dev/null &
    echo "[s] lmi-qrtr-ns 已启动"
fi

# ==== WiFi（QCA6391）====
# 必须在 qrtr-ns 之后；写 /dev/wlan 会同步等 FW_READY + qcacld probe（约 5-10s），
# 放后台避免拖慢 SSH 就绪。
if [ -x /usr/local/bin/lmi-wifi-on ]; then
    setsid /usr/local/bin/lmi-wifi-on >/var/log/lmi-wifi-on.boot.log 2>&1 < /dev/null &
    echo "[s] lmi-wifi-on 已在后台启动"
    # 连上指定网络（凭据在 /etc/lmi-wifi.secret）
    if [ -x /usr/local/bin/lmi-wifi-boot ]; then
        setsid /usr/local/bin/lmi-wifi-boot >/dev/null 2>&1 < /dev/null &
        echo "[s] lmi-wifi-boot 已在后台启动"
    fi
fi

# ==== WiFi 断线自动重连看门狗 ====
# 三级恢复：接口消失 -> lmi-wifi-on；未关联 -> lmi-wifi-connect；无 IP -> udhcpc
# 内部延迟 90s 启动，等 wifi-boot 先完成，避免双份 wpa_supplicant
if [ -x /usr/local/bin/lmi-wifi-watchdog ]; then
    if ! pgrep -f lmi-wifi-watchdog >/dev/null 2>&1; then
        setsid /usr/local/bin/lmi-wifi-watchdog >/dev/null 2>&1 < /dev/null &
        echo "[s] lmi-wifi-watchdog 已在后台启动"
    fi
fi

# ==== 联网校时（后台，排在 WiFi 之后）====
# 本机无 RTC 电池，/dev/rtc0 每次开机都读出 1970，唯一出路是联网校时。
# 不能同步调用：lmi-timesync 内部要等路由 30s + 重试 6 轮，最坏 60s+，
# 会把后面的启动全拖住；而且执行到这一行时 WiFi 才刚被拉起来，还没通。
if [ -x /usr/local/bin/lmi-timesync-boot ]; then
    setsid /usr/local/bin/lmi-timesync-boot >/dev/null 2>&1 < /dev/null &
    echo "[s] lmi-timesync-boot 已在后台启动"
fi

# ==== CPU 省电策略 ====
# 内核默认 governor=performance（8 核全锁最高频），空载也满频烧电。
# eco 档 = schedutil + 大核 940MHz，实测放电 0.76W（原始 1.98W），
# 且 cpu-1-3 温度从 56C 降到 43C。需要性能时手动 `lmi-cpu-mode balanced|perf`
if [ -x /usr/local/bin/lmi-cpu-mode ]; then
    /usr/local/bin/lmi-cpu-mode eco
    echo "[s] CPU 已切到 eco 档（0.76W）"
fi

echo "[s] rootfs setup done"

# ==== 长期插电电池保护 ====
# 实测结论：本机停充后不会转由充电器供电，而是继续吃电池（+116mA），
# 所以"限充 40-80%"反而造成一天 1.3 次充放循环，比满电更伤。
# 默认只做温度保险：>=42C 停充，<=38C 恢复。详见 lmi-charge-guard 头部注释。
#
# 判重必须用 PIDF，不能用 pgrep -f：后者会匹配到任何命令行里
# 含 "lmi-charge-guard" 的进程（例如运维时 ssh 进去敲的那条命令）。
CG_PIDF=/var/run/lmi-charge-guard.pid
if [ -x /usr/local/bin/lmi-charge-guard ]; then
    if [ -f "$CG_PIDF" ] && kill -0 "$(cat "$CG_PIDF" 2>/dev/null)" 2>/dev/null; then
        echo "[s] lmi-charge-guard 已在运行 (pid $(cat "$CG_PIDF"))"
    else
        rm -f "$CG_PIDF"
        setsid /usr/local/bin/lmi-charge-guard start >/dev/null 2>&1 </dev/null &
        echo "[s] lmi-charge-guard 已启动（温度保护模式）"
    fi
fi
