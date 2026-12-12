#!/usr/bin/env python3
# ============================================================================
# build-safe.py —— 构建"安全版"启动镜像 boot-safe.img
#
# 与 boot-final.img 的两个关键区别：
#   A. **不做 switch_root**（默认），rootfs 只用 chroot 借壳
#   B. 把必要配置**真正写进 rootfs 磁盘**，而不是只在临时会话里改
#
# 背景（已核实的证据）：
#   1. boot-final.img 在 switch_root 之后，手机从 USB 上完全消失
#      （不是 fastboot、不是 RNDIS、不是 EDL），彻底失联。
#   2. 事后挂载检查 pmbootstrap chroot 和 images/xiaomi-lmi.img，
#      **两份都是原版**：没有 authorized_keys、fstab 里 /boot 还在、
#      没有 /etc/local.d/lmi-usbnet.start、/etc/dropbear 是空的。
#      => 之前那些"改好了"的配置只存在于当时的临时会话里，从未落盘。
#      这也是为什么 SSH 只成功过一次、重启就全没了。
#
# 安全版的设计原则：**任何情况下都不放弃 telnet 生命线**。
#   1. initramfs 永远保持 PID 1，永不 exec 出去（除非手动放逃生门文件）
#   2. USB gadget（acm + rndis）由 initramfs 建立并持有
#   3. telnetd 常驻，主循环每 20s 检查一次，挂了就重拉
#   4. rootfs 以 bind-mount 方式喂给 chroot，在 chroot 里跑 .lmi-setup.sh：
#      补 authorized_keys / 注释 fstab 的 /boot / 写 local.d 自愈脚本 /
#      写 NetworkManager 忽略 usb0 / 生成 dropbear host key / 起 dropbear:22
#   5. 引导日志写进 rootfs 的 /lmi-boot.log，重启后还能回看
#   6. 想切回完整系统：SSH 进去 `touch /lmi-go-switch` 再重启
#
# 内核 / dtb / cmdline 逐字节沿用 boot-pmos-net.img，只换 ramdisk。
# ============================================================================
import struct, gzip, os, sys, hashlib, io

ROOT = os.path.dirname(os.path.abspath(__file__))
SRC  = os.path.join(ROOT, "images", "boot-pmos-net.img")
OUT  = os.path.join(ROOT, "images", "boot-safe.img")
PUBKEY_FILE = os.path.join(ROOT, ".ssh", "lmi_key.pub")

HDR = {
    "kernel_size": 8, "kernel_addr": 12,
    "ramdisk_size": 16, "ramdisk_addr": 20,
    "second_size": 24, "second_addr": 28,
    "tags_addr": 32,
    "page_size": 36, "header_version": 40,
    "os_version": 44,
    "dtb_size": 0x670, "dtb_addr": 0x674,
}

def fail(msg):
    print(f"\n!!! 失败: {msg}")
    sys.exit(1)

# ---------------------------------------------------------------- cpio 读写
def read_newc(raw):
    ents, i = [], 0
    while True:
        if raw[i:i+6] not in (b"070701", b"070702"):
            fail(f"cpio 解析中断于偏移 {i}")
        h = raw[i:i+110]
        f = [int(h[6+8*k:6+8*k+8], 16) for k in range(13)]
        ino, mode, uid, gid, nlink, mtime, fsize = f[0], f[1], f[2], f[3], f[4], f[5], f[6]
        dmaj, dmin, rmaj, rmin, nsize = f[7], f[8], f[9], f[10], f[11]
        name = raw[i+110:i+110+nsize-1].decode("utf-8", "surrogateescape")
        doff = (i + 110 + nsize + 3) & ~3
        data = raw[doff:doff+fsize]
        ents.append(dict(name=name, mode=mode, uid=uid, gid=gid, nlink=nlink,
                         mtime=mtime, data=data, dmaj=dmaj, dmin=dmin,
                         rmaj=rmaj, rmin=rmin, ino=ino))
        if name == "TRAILER!!!":
            break
        i = (doff + fsize + 3) & ~3
    return ents

def write_newc(ents):
    out, ino = io.BytesIO(), 100
    for e in ents:
        # newc: namesize 必须包含结尾 NUL
        name = e["name"].encode("utf-8", "surrogateescape") + b"\0"
        nsz = len(name)
        if e["name"] == "TRAILER!!!":
            hdr = b"070701" + ("".join("%08X" % v for v in
                    (0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, nsz, 0))).encode()
            out.write(hdr); out.write(name)
            out.write(b"\0" * ((-(110 + nsz)) % 4))
            break
        ino += 1
        data = e["data"]
        hdr = b"070701" + ("".join("%08X" % v for v in
                (ino, e["mode"], e["uid"], e["gid"], e["nlink"], e["mtime"],
                 len(data), e["dmaj"], e["dmin"], e["rmaj"], e["rmin"],
                 nsz, 0))).encode()
        out.write(hdr); out.write(name)
        out.write(b"\0" * ((-(110 + nsz)) % 4))
        out.write(data)
        out.write(b"\0" * ((-len(data)) % 4))
    return out.getvalue()

# ---------------------------------------------------------------- rootfs 自愈脚本
# 在 chroot 里执行，把"必须落盘"的配置全部写实。
# 注意：这段会被原样写进 rootfs 的 /.lmi-setup.sh，缩进不要用 Tab。
ROOTFS_SETUP = r'''#!/bin/sh
# lmi rootfs 自愈配置（由 boot-safe.img 的 init 写入并执行）
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
PUB="__PUBKEY__"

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
opt router 172.16.42.1
opt dns 172.16.42.1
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

# 9) 出网：默认路由指向 USB 对端（Windows 主机 172.16.42.2）
#    主机侧需已建 WinNAT（enable-nat.ps1）；没有 NAT 时这条路由只是静默丢弃，无害
if command -v ip >/dev/null 2>&1; then
    ip route replace default via 172.16.42.2 dev usb0 2>/dev/null && echo "[s] 默认路由 -> 172.16.42.2"
fi
# DNS 只在缺失/为空时补，避免覆盖 NetworkManager 自己写的配置
if [ ! -s /etc/resolv.conf ] || ! grep -q nameserver /etc/resolv.conf 2>/dev/null; then
    printf 'nameserver 223.5.5.5\nnameserver 119.29.29.29\n' > /etc/resolv.conf
    echo "[s] resolv.conf 已写入"
fi

# 10) 回环接口（initramfs 默认没拉起 lo，Node/Python 访问 127.0.0.1 会超时）
ip link set lo up 2>/dev/null && echo "[s] lo 已拉起"

# 11) cgroup v1 挂载（docker/runc 必需；initramfs 的 init 不做这件事）
if ! grep -qs 'cgroup_root' /proc/mounts; then
    mkdir -p /sys/fs/cgroup
    mount -t tmpfs -o mode=755 cgroup_root /sys/fs/cgroup 2>/dev/null
    for _s in cpuset cpu cpuacct blkio memory devices freezer pids net_cls net_prio perf_event; do
        mkdir -p "/sys/fs/cgroup/$_s"
        mount -t cgroup -o "$_s" cgroup "/sys/fs/cgroup/$_s" 2>/dev/null
    done
    echo "[s] cgroup v1 已挂载: $(ls /sys/fs/cgroup | tr '\n' ' ')"
fi
# 12) 容器互通需要转发
if [ -w /proc/sys/net/ipv4/ip_forward ]; then echo 1 > /proc/sys/net/ipv4/ip_forward; fi

# 13) Docker 守护进程（OpenRC 在 chroot 下起不来：cannot start docker as sysfs would not start）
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

# 14) 校时（必须放最后：开机初 USB 在 Windows 侧重新枚举、WinNAT 未稳，早跑必失败）
#     两个坑：① ntpd 从 1970 起跳超过 panic 阈值，返回 0 却不改时间，不可信
#             ② init 环境 PATH 不含 /usr/local/bin，必须绝对路径调用
if [ -x /usr/local/bin/lmi-timesync ]; then
    /usr/local/bin/lmi-timesync || echo "[s] 校时失败（不影响本地运行）"
fi

echo "[s] rootfs setup done"
'''

# ---------------------------------------------------------------- 安全版 init
SAFE_INIT = r'''#!/bin/busybox ash
# ============================================================
# lmi 安全版 init
#   原则：initramfs 永远是 PID 1，永不 exec 出去；
#         telnet 生命线永不放弃；rootfs 只用 chroot 借壳。
# ============================================================
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
ROOT_UUID=5d7553f3-7498-4444-a92f-a06d90bcd5ad
NR=/newroot
LOG=/tmp/lmi.log

say() { echo "[lmi] $*" >&2; echo "[lmi] $*" >> "$LOG" 2>/dev/null; }

: > "$LOG"
/bin/busybox --install -s 2>/dev/null
/bin/busybox-extras --install -s 2>/dev/null

mkdir -p /proc /sys /dev /dev/pts /tmp /run "$NR" /sys/kernel/config
mount -t proc     proc     /proc              2>/dev/null
mount -t sysfs    sysfs    /sys               2>/dev/null
mount -t devtmpfs devtmpfs /dev               2>/dev/null
mkdir -p /dev/pts
mount -t devpts   devpts   /dev/pts           2>/dev/null
mount -t tmpfs    tmpfs    /run               2>/dev/null
mount -t tmpfs    tmpfs    /tmp               2>/dev/null
mount -t configfs none     /sys/kernel/config 2>/dev/null
ln -sf /proc/self/fd /dev/fd 2>/dev/null

say "=== safe init start ==="
say "uptime $(cat /proc/uptime 2>/dev/null | cut -d' ' -f1)s"

# ---------- 0. 电量（上次失联最可疑的原因之一）----------
for b in /sys/class/power_supply/*; do
    if [ -r "$b/capacity" ]; then
        say "battery $(basename "$b"): $(cat "$b/capacity" 2>/dev/null)% $(cat "$b/status" 2>/dev/null)"
    fi
done

# ---------- 1. USB 复合设备（唯一通道，initramfs 永久持有）----------
UDC=""
n=0
while [ $n -lt 150 ]; do
    for u in /sys/class/udc/*; do
        [ -e "$u" ] && { UDC=$(basename "$u"); break; }
    done
    [ -n "$UDC" ] && break
    n=$((n+1)); sleep 0.2
done
say "UDC=${UDC:-none}"

G=/sys/kernel/config/usb_gadget/lmi
mkdir -p "$G"
echo 0x0525 > "$G/idVendor"
echo 0xa4a2 > "$G/idProduct"
echo 0x0100 > "$G/bcdDevice"
echo 0x0200 > "$G/bcdUSB"
mkdir -p "$G/strings/0x409"
echo "lmi0001" > "$G/strings/0x409/serialnumber"
echo "lmi"     > "$G/strings/0x409/manufacturer"
echo "lmi"     > "$G/strings/0x409/product"
mkdir -p "$G/configs/c.1/strings/0x409"
echo "usb"     > "$G/configs/c.1/strings/0x409/configuration"
mkdir -p "$G/functions/acm.GS0" "$G/functions/rndis.usb0"
ln -sf "$G/functions/acm.GS0"    "$G/configs/c.1/" 2>/dev/null
ln -sf "$G/functions/rndis.usb0" "$G/configs/c.1/" 2>/dev/null
[ -n "$UDC" ] && echo "$UDC" > "$G/UDC"

n=0
while [ $n -lt 100 ]; do
    ifconfig usb0 >/dev/null 2>&1 && break
    n=$((n+1)); sleep 0.2
done
ifconfig usb0 172.16.42.1 netmask 255.255.255.0 up 2>/dev/null
say "usb0 = $(ifconfig usb0 2>/dev/null | grep -o '172\.16\.42\.1')"

# DHCP：注意 initramfs 的 busybox-extras 里**没有 unudhcpd**，只有 udhcpd；
# 而且这个 busybox 的 udhcpd 不支持 -l，租约文件必须写在配置里的 lease_file。
cat > /tmp/udhcpd.conf <<'EOF'
start 172.16.42.2
end 172.16.42.2
interface usb0
max_leases 1
lease_file /tmp/udhcpd.leases
opt subnet 255.255.255.0
opt router 172.16.42.1
opt dns 172.16.42.1
opt lease 86400
EOF
touch /tmp/udhcpd.leases
( while :; do udhcpd -f /tmp/udhcpd.conf 2>/dev/null; sleep 2; done ) &
( while :; do telnetd -l /bin/sh 2>/dev/null; sleep 1; done ) &
say "udhcpd + telnetd 已开 -> 172.16.42.1:23"

# ---------- 2. 找根分区 ----------
DEV=""
n=0
while [ $n -lt 40 ]; do
    [ -e /dev/sda34 ] && { DEV=/dev/sda34; break; }
    n=$((n+1)); sleep 0.25
done
if [ -z "$DEV" ]; then
    DEV=$(blkid -U "$ROOT_UUID" 2>/dev/null | head -1)
    say "sda34 不存在，UUID 查到: ${DEV:-none}"
fi
say "root dev = ${DEV:-none}"

# ---------- 3. 挂根分区 ----------
if [ -n "$DEV" ]; then
    if ! mount -t ext4 "$DEV" "$NR" 2>/dev/null; then
        # initramfs 里没有 e2fsck，先确认再调用，避免空转还假装修复过
        if command -v e2fsck >/dev/null 2>&1; then
            say "挂载失败，e2fsck -p 后重试"
            e2fsck -p "$DEV" >/dev/null 2>&1
        else
            say "挂载失败，initramfs 无 e2fsck，直接重试一次"
        fi
        sleep 1
        mount -t ext4 "$DEV" "$NR" 2>/dev/null
    fi
fi

if ! mountpoint -q "$NR" 2>/dev/null; then
    say "!!! 根分区挂不上 —— 停在 telnet shell（172.16.42.1:23）"
    while :; do sleep 30; done
fi
say "root mounted, / = $(ls "$NR" 2>/dev/null | tr '\n' ' ')"
cp "$LOG" "$NR/lmi-boot.log" 2>/dev/null

# ---------- 4. 逃生门：存在 /lmi-go-switch 才交棒给完整系统 ----------
if [ -f "$NR/lmi-go-switch" ] && [ -x "$NR/sbin/init" ]; then
    say "发现 /lmi-go-switch -> switch_root 交给完整系统"
    cp "$LOG" "$NR/lmi-boot.log" 2>/dev/null
    sync; sleep 1
    exec switch_root "$NR" /sbin/init
fi

# ---------- 5. chroot 进 rootfs，落盘自愈配置 + 起 sshd ----------
for d in dev proc sys run tmp; do
    [ -d "$NR/$d" ] || mkdir -p "$NR/$d" 2>/dev/null
    mount --bind "/$d" "$NR/$d" 2>/dev/null
done
mkdir -p "$NR/dev/pts" 2>/dev/null
mount --bind /dev/pts "$NR/dev/pts" 2>/dev/null

# 把 initramfs 里的自愈脚本送进 rootfs（之前漏了这一步，导致 SSH 起不来）
if [ -f /.lmi-setup.sh ] && [ ! -x "$NR/.lmi-setup.sh" ]; then
    cp /.lmi-setup.sh "$NR/.lmi-setup.sh" 2>/dev/null && chmod +x "$NR/.lmi-setup.sh" 2>/dev/null \
        && say "自愈脚本已放入 rootfs"
fi
say "chroot: 执行 rootfs 自愈配置"
if [ -x "$NR/.lmi-setup.sh" ]; then
    chroot "$NR" /.lmi-setup.sh 2>&1 | while IFS= read -r l; do say "  $l"; done
else
    say "!!! 找不到 $NR/.lmi-setup.sh，跳过配置"
fi

cp "$LOG" "$NR/lmi-boot.log" 2>/dev/null
say "=== safe mode 就绪：ssh 22 / ssh 2222 / telnet 23 @ 172.16.42.1 ==="

# ---------- 6. 主循环：永不退出，生命线挂了就重拉 ----------
n=0
while :; do
    n=$((n+1))
    if ! pidof telnetd >/dev/null 2>&1; then
        say "telnetd 掉了，重拉"
        telnetd -l /bin/sh 2>/dev/null
    fi
    if ! ifconfig usb0 >/dev/null 2>&1; then
        say "usb0 掉了，重配"
        ifconfig usb0 172.16.42.1 netmask 255.255.255.0 up 2>/dev/null
    fi
    # dropbear 看门狗：掉了就在 chroot 里重拉，SSH 不能靠运气
    if [ -x "$NR/usr/sbin/dropbear" ] && ! pgrep -f "dropbear -R -p 22" >/dev/null 2>&1; then
        say "dropbear 掉了，重拉"
        chroot "$NR" /usr/sbin/dropbear -R -p 22 -P /run/dropbear.pid >/dev/null 2>&1
    fi
    if [ $((n % 15)) -eq 0 ]; then
        cp "$LOG" "$NR/lmi-boot.log" 2>/dev/null
    fi
    sleep 20
done
'''

def main():
    print("=" * 70)
    print("build-safe.py  —— 构建安全版镜像（默认不 switch_root + rootfs 自愈）")
    print("=" * 70)

    print("\n步骤 0: 读公钥")
    if not os.path.exists(PUBKEY_FILE):
        fail(f"找不到 {PUBKEY_FILE}")
    pub = open(PUBKEY_FILE, encoding="utf-8").read().strip()
    if not pub.startswith("ssh-ed25519 "):
        fail("公钥格式不对")
    print(f"  {pub[:60]}…")

    print("\n步骤 1: 读源镜像")
    d = open(SRC, "rb").read()
    if d[:8] != b"ANDROID!":
        fail("源镜像不是 Android boot image")
    ks = struct.unpack_from("<I", d, HDR["kernel_size"])[0]
    rs = struct.unpack_from("<I", d, HDR["ramdisk_size"])[0]
    ss = struct.unpack_from("<I", d, HDR["second_size"])[0]
    pg = struct.unpack_from("<I", d, HDR["page_size"])[0]
    ds = struct.unpack_from("<I", d, HDR["dtb_size"])[0]
    A = lambda n: (n + pg - 1) // pg * pg
    o = pg
    kernel = d[o:o+ks];  o += A(ks)
    ramdisk = d[o:o+rs]; o += A(rs)
    second = d[o:o+ss];  o += A(ss)
    dtb = d[o:o+ds]
    header = d[:pg]
    cmdline = d[0x40:0x240].split(b"\0")[0]
    print(f"  kernel {ks}  ramdisk {rs}  dtb {ds}  page {pg}")
    print(f"  cmdline: {cmdline.decode()[:110]}...")

    print("\n步骤 2: 解 ramdisk")
    raw = gzip.decompress(ramdisk)
    ents = read_newc(raw)
    names = [e["name"] for e in ents]
    print(f"  条目 {len(ents)}")
    if "init" not in names:
        fail("ramdisk 里没有 init")

    print("\n步骤 3: 写 rootfs 自愈脚本到 /lmi-setup.sh")
    setup_body = ROOTFS_SETUP.replace("__PUBKEY__", pub).encode("utf-8")
    tpl = dict(ents[0])
    tpl.update(name=".lmi-setup.sh", data=setup_body, mode=0o100755,
               uid=0, gid=0, nlink=1)
    if ".lmi-setup.sh" in names:
        ents[names.index(".lmi-setup.sh")] = tpl
    else:
        ents.insert(len(ents) - 1, tpl)   # 插在 TRAILER 之前
    names = [e["name"] for e in ents]
    print(f"  /.lmi-setup.sh  {len(setup_body)} 字节")

    print("\n步骤 4: 替换 init 为安全版脚本")
    old = [e for e in ents if e["name"] == "init"][0]
    body = SAFE_INIT.encode("utf-8")
    new_init = dict(old)
    new_init["data"] = body
    new_init["mode"] = 0o100755
    ents[names.index("init")] = new_init
    print(f"  原 init {len(old['data'])} 字节 -> 新 init {len(body)} 字节")

    print("\n步骤 5: 重新打包 cpio + gzip")
    new_cpio = write_newc(ents)
    print(f"  cpio {len(new_cpio)} 字节")
    buf = io.BytesIO()
    with gzip.GzipFile(fileobj=buf, mode="wb", compresslevel=9, mtime=0) as gz:
        gz.write(new_cpio)
    new_rd = buf.getvalue()
    print(f"  gzip {len(new_rd)} 字节")

    print("\n步骤 6: 组装 boot 镜像")
    h = bytearray(header)
    struct.pack_into("<I", h, HDR["ramdisk_size"], len(new_rd))
    def al(b): return b + b"\0" * ((-len(b)) % pg)
    img = al(bytes(h)) + al(kernel) + al(new_rd) + al(second) + dtb
    open(OUT, "wb").write(img)
    md5 = hashlib.md5(img).hexdigest()
    # 旁注文件：二进制写，避免 Windows 把 \n 变成 \r\n（会让 bash 的 read 读到多余 \r）
    with open(OUT + ".md5", "wb") as f:
        f.write(f"{md5}  {len(img)}\n".encode("ascii"))
    print(f"  {OUT}")
    print(f"  {len(img)} 字节  md5={md5}")

    print("\n步骤 7: 自检")
    v = open(OUT, "rb").read()
    checks = []
    def ck(name, cond): checks.append((name, bool(cond)))

    ck("magic", v[:8] == b"ANDROID!")
    ck("page=4096", struct.unpack_from("<I", v, HDR["page_size"])[0] == 4096)
    ck("header_version=2", struct.unpack_from("<I", v, HDR["header_version"])[0] == 2)
    ck("header_size=1660", struct.unpack_from("<I", v, 0x66C)[0] == 1660)
    ck("kernel 逐字节等于源", v[pg:pg+ks] == kernel)
    vo = pg + A(ks)
    vrs = struct.unpack_from("<I", v, HDR["ramdisk_size"])[0]
    ck("ramdisk 是 gzip", v[vo:vo+2] == b"\x1f\x8b")
    vraw = gzip.decompress(v[vo:vo+vrs])
    vent = read_newc(vraw)
    vnames = [e["name"] for e in vent]
    vinit = [e for e in vent if e["name"] == "init"][0]
    ib = vinit["data"]

    ck("init 是安全版", b"safe init start" in ib)
    ck("init 0755", (vinit["mode"] & 0o777) == 0o755)
    ck("init shebang", ib.startswith(b"#!/bin/busybox ash"))
    ck("含 acm.GS0", b"functions/acm.GS0" in ib)
    ck("含 rndis.usb0", b"functions/rndis.usb0" in ib)
    ck("含 telnetd", b"telnetd -l /bin/sh" in ib)
    ck("DHCP 用 udhcpd（initramfs 无 unudhcpd）",
       b"udhcpd -f /tmp/udhcpd.conf" in ib and b"unudhcpd -i usb0" not in ib)
    ck("udhcpd 不用 -l（该 busybox 不支持）", b"udhcpd -f -l" not in ib)
    ck("租约文件写在配置里", b"lease_file /tmp/udhcpd.leases" in ib)
    ck("e2fsck 有存在性判断", b"command -v e2fsck" in ib)
    ck("含根 UUID", b"5d7553f3-7498-4444-a92f-a06d90bcd5ad" in ib)
    ck("含 devpts", b"/dev/pts" in ib)
    ck("含电量检查", b"power_supply" in ib)
    ck("含落盘日志", b"lmi-boot.log" in ib)
    ck("含 telnet 重拉", b"pidof telnetd" in ib)
    ck("switch_root 只在逃生门内", ib.count(b"exec switch_root") == 1 and b"lmi-go-switch" in ib)
    ck("调用了 rootfs 自愈脚本", b".lmi-setup.sh" in ib)

    ck("/.lmi-setup.sh 在 ramdisk 里", ".lmi-setup.sh" in vnames)
    setup = [e for e in vent if e["name"] == ".lmi-setup.sh"][0]
    sb = setup["data"]
    ck("自愈脚本 0755", (setup["mode"] & 0o777) == 0o755)
    ck("自愈脚本含公钥", pub.encode() in sb)
    ck("自愈脚本注释 fstab /boot", b"/boot" in sb and b"fstab" in sb)
    ck("自愈脚本写 authorized_keys", b"authorized_keys" in sb)
    ck("自愈脚本写 local.d", b"/etc/local.d/lmi-usbnet.start" in sb)
    ck("自愈脚本写 NM 忽略 usb0", b"99-ignore-usb0.conf" in sb)
    ck("自愈脚本起 dropbear", b"dropbear -R -p 22" in sb)
    ck("自愈脚本起 sshd 备用", b"sshd -p 2222" in sb)

    ck("busybox 仍在", "usr/bin/busybox" in vnames)
    ck("busybox-extras 仍在", "usr/bin/busybox-extras" in vnames)
    ck("/bin -> usr/bin 仍在", any(e["name"] == "bin" and e["data"] == b"usr/bin" for e in vent))
    vdo = vo + A(vrs) + A(ss)
    ck("dtb 逐字节等于源", v[vdo:vdo+ds] == dtb)
    ck("dtb 是 FDT", v[vdo:vdo+4] == b"\xd0\x0d\xfe\xed")
    ck("cmdline 含 console=ttyMSM0", b"console=ttyMSM0" in v[0x40:0x240])
    ck("cmdline 含 pmos_root_uuid", b"pmos_root_uuid=" in v[0x40:0x240])

    print()
    ok = True
    for name, cond in checks:
        print(f"  [{'OK' if cond else '!!'}] {name}")
        if not cond:
            ok = False
    if not ok:
        fail("自检未通过")
    print(f"\n全部 {len(checks)} 项自检通过")
    print(f"\n产物: {OUT}")
    print(f"      md5={md5}  size={len(img)}")
    print(f"旁注: {OUT}.md5")
    print("\n用法：")
    print("  bash safe-run.sh --check   # 只校验，不碰设备")
    print("  bash safe-run.sh           # 刷入并等 telnet/ssh 起来")

if __name__ == "__main__":
    main()
