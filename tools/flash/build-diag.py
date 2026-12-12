#!/usr/bin/env python3
# ============================================================================
# build-diag.py —— 构建"最小诊断镜像" boot-diag.img
#
# 目的：回答唯一一个问题 —— 这个内核到底能不能起来？
#
# 做法：把 pmOS 那套复杂 init 全部替换成一个 20 行的最小 init，只做：
#   1. busybox --install -s（把 applet 链接装好）
#   2. 挂 proc / sys / dev / devpts
#   3. 找 UDC，用 configfs 建一个 USB 复合设备：CDC-ACM 串口 + RNDIS 网卡
#   4. usb0 设 172.16.42.1，起 telnetd
#
# 判据（任何一个出现就说明内核活了）：
#   a) Windows 多出一个 COM 口（CDC-ACM，免驱）
#   b) Windows 多出一个网卡 / 拿到 172.16.42.x
#   c) 172.16.42.1:23 能连上
#
# 内核 / dtb / cmdline 全部逐字节沿用 boot-pmos-net.img，只换 ramdisk。
# 产物用 `fastboot boot` 在内存里跑，不写任何分区。
# ============================================================================
import struct, gzip, os, sys, hashlib, io

ROOT = os.path.dirname(os.path.abspath(__file__))
SRC  = os.path.join(ROOT, "images", "boot-pmos-net.img")
OUT  = os.path.join(ROOT, "images", "boot-diag.img")
CPIO = os.path.join(ROOT, "images", "_ramdisk_pmos.cpio")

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

# ---------------------------------------------------------------- 诊断 init
DIAG_INIT = r'''#!/bin/busybox ash
# ============================================================
# lmi 最小诊断 init —— 不做 pmOS 那套，只证明内核活着
# 判据：COM 口 / 网卡 / telnet 22 任一出现，即内核已启动
# ============================================================
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

echo "=============================================="
echo " lmi diag init 启动"
echo "=============================================="

# 1) 装 applet 链接（/bin/sh /bin/mount /bin/cat 等）
/bin/busybox --install -s 2>/dev/null
/bin/busybox-extras --install -s 2>/dev/null

# 2) 挂伪文件系统（devtmpfs 内核会自动挂，这里兜底）
mkdir -p /proc /sys /dev /dev/pts /tmp /run /sys/kernel/config
mount -t proc     proc     /proc           2>/dev/null
mount -t sysfs    sysfs    /sys            2>/dev/null
mount -t devtmpfs devtmpfs /dev            2>/dev/null
mkdir -p /dev/pts
mount -t devpts   devpts   /dev/pts        2>/dev/null
mount -t tmpfs    tmpfs    /tmp            2>/dev/null

echo "--- uname ---"
uname -a
echo "--- cmdline ---"
cat /proc/cmdline
echo "--- 有 /dev/console 吗 ---"
ls -l /dev/console /dev/null 2>&1

# 3) 等 UDC 出现（dwc3 控制器）
UDC=""
n=0
while [ $n -lt 150 ]; do
    for u in /sys/class/udc/*; do
        if [ -e "$u" ]; then
            UDC=$(basename "$u")
            break
        fi
    done
    [ -n "$UDC" ] && break
    n=$((n+1))
    sleep 0.2
done
echo "--- UDC = ${UDC:-<没有>} ---"
ls -l /sys/class/udc/ 2>&1

# 4) configfs 建复合设备：CDC-ACM（免驱 COM 口）+ RNDIS（网卡）
mount -t configfs none /sys/kernel/config 2>/dev/null
G=/sys/kernel/config/usb_gadget/lmi
mkdir -p "$G"
echo 0x0525 > "$G/idVendor"
echo 0xa4a2 > "$G/idProduct"
echo 0x0100 > "$G/bcdDevice"
echo 0x0200 > "$G/bcdUSB"
mkdir -p "$G/strings/0x409"
echo "lmidiag0001" > "$G/strings/0x409/serialnumber"
echo "lmi"         > "$G/strings/0x409/manufacturer"
echo "lmi diag"    > "$G/strings/0x409/product"
mkdir -p "$G/configs/c.1/strings/0x409"
echo "diag"        > "$G/configs/c.1/strings/0x409/configuration"

mkdir -p "$G/functions/acm.GS0"
mkdir -p "$G/functions/rndis.usb0"
ln -sf "$G/functions/acm.GS0"    "$G/configs/c.1/" 2>/dev/null
ln -sf "$G/functions/rndis.usb0" "$G/configs/c.1/" 2>/dev/null

echo "--- 已建 functions ---"
ls -l "$G/functions/" 2>&1
ls -l "$G/configs/c.1/" 2>&1

if [ -n "$UDC" ]; then
    echo "$UDC" > "$G/UDC"
    echo "--- 已绑定 UDC: $UDC ---"
else
    echo "!!! 没有 UDC，gadget 无法绑定"
fi
ls -l /sys/class/udc/ 2>&1

# 5) 网络地址
n=0
while [ $n -lt 100 ]; do
    ifconfig usb0 >/dev/null 2>&1 && break
    n=$((n+1)); sleep 0.2
done
ifconfig usb0 172.16.42.1 netmask 255.255.255.0 up 2>/dev/null
echo "--- ifconfig ---"
ifconfig -a 2>&1

# 5b) 自带 DHCP：initramfs 里**没有 unudhcpd**，只有 busybox-extras 的 udhcpd。
#     而且这个版本的 udhcpd 不支持 -l，租约文件必须写在配置的 lease_file 里。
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
(
  while :; do
    udhcpd -f /tmp/udhcpd.conf 2>/dev/null
    sleep 2
  done
) &
echo "--- udhcpd 已启动 (172.16.42.1 -> 172.16.42.2) ---"

# 6) telnetd（无密码直入 sh），失败就重试
(
  while :; do
    telnetd -l /bin/sh 2>/dev/null
    sleep 1
  done
) &
echo "--- telnetd 已启动 ---"

# 7) 常驻，不退出（退出内核会 panic）
while :; do
    sleep 30
done
'''

def main():
    print("=" * 70)
    print("build-diag.py  —— 构建最小诊断镜像")
    print("=" * 70)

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
    print(f"  条目 {len(ents)}")
    names = [e["name"] for e in ents]
    if "init" not in names:
        fail("ramdisk 里没有 init")

    print("\n步骤 3: 替换 init 为最小诊断脚本")
    old = [e for e in ents if e["name"] == "init"][0]
    body = DIAG_INIT.encode("utf-8")
    new_init = dict(old)
    new_init["data"] = body
    new_init["mode"] = 0o100755
    ents[names.index("init")] = new_init
    print(f"  原 init {len(old['data'])} 字节 -> 新 init {len(body)} 字节")

    print("\n步骤 4: 重新打包 cpio + gzip")
    new_cpio = write_newc(ents)
    print(f"  cpio {len(new_cpio)} 字节")
    buf = io.BytesIO()
    with gzip.GzipFile(fileobj=buf, mode="wb", compresslevel=9, mtime=0) as gz:
        gz.write(new_cpio)
    new_rd = buf.getvalue()
    print(f"  gzip {len(new_rd)} 字节")

    print("\n步骤 5: 组装 boot 镜像")
    h = bytearray(header)
    struct.pack_into("<I", h, HDR["ramdisk_size"], len(new_rd))
    def al(b): return b + b"\0" * ((-len(b)) % pg)
    img = al(bytes(h)) + al(kernel) + al(new_rd) + al(second) + dtb
    open(OUT, "wb").write(img)
    md5 = hashlib.md5(img).hexdigest()
    print(f"  {OUT}")
    print(f"  {len(img)} 字节  md5={md5}")

    print("\n步骤 6: 自检")
    v = open(OUT, "rb").read()
    checks = []
    def ck(name, cond):
        checks.append((name, bool(cond)))

    ck("magic", v[:8] == b"ANDROID!")
    ck("page=4096", struct.unpack_from("<I", v, HDR["page_size"])[0] == 4096)
    ck("header_version=2", struct.unpack_from("<I", v, HDR["header_version"])[0] == 2)
    ck("kernel 逐字节等于源", v[pg:pg+ks] == kernel)
    vo = pg + A(ks)
    vrs = struct.unpack_from("<I", v, HDR["ramdisk_size"])[0]
    ck("ramdisk 是 gzip", v[vo:vo+2] == b"\x1f\x8b")
    vraw = gzip.decompress(v[vo:vo+vrs])
    vent = read_newc(vraw)
    vinit = [e for e in vent if e["name"] == "init"][0]
    ck("init 是诊断脚本", b"lmi diag init" in vinit["data"])
    ck("init 0755", (vinit["mode"] & 0o777) == 0o755)
    ck("init shebang 正确", vinit["data"].startswith(b"#!/bin/busybox ash"))
    ck("含 acm.GS0", b"functions/acm.GS0" in vinit["data"])
    ck("含 rndis.usb0", b"functions/rndis.usb0" in vinit["data"])
    ck("含 telnetd", b"telnetd -l /bin/sh" in vinit["data"])
    ck("DHCP 用 udhcpd（无 unudhcpd）",
       b"udhcpd -f /tmp/udhcpd.conf" in vinit["data"] and b"unudhcpd -i usb0" not in vinit["data"])
    ck("租约文件写在配置里", b"lease_file /tmp/udhcpd.leases" in vinit["data"])
    ck("udhcpd 不用 -l", b"udhcpd -f -l" not in vinit["data"])
    ck("含 devpts 挂载", b"/dev/pts" in vinit["data"])
    ck("busybox 仍在", any(e["name"] == "usr/bin/busybox" for e in vent))
    ck("busybox-extras 仍在", any(e["name"] == "usr/bin/busybox-extras" for e in vent))
    ck("/bin -> usr/bin 仍在", any(e["name"] == "bin" and e["data"] == b"usr/bin" for e in vent))
    vdo = vo + A(vrs) + A(ss)
    ck("dtb 逐字节等于源", v[vdo:vdo+ds] == dtb)
    ck("dtb 是 FDT", v[vdo:vdo+4] == b"\xd0\x0d\xfe\xed")
    ck("cmdline 含 console=ttyMSM0", b"console=ttyMSM0" in v[0x40:0x240])

    print()
    ok = True
    for name, cond in checks:
        print(f"  [{'OK' if cond else '!!'}] {name}")
        if not cond:
            ok = False
    if not ok:
        fail("自检未通过")
    print(f"\n全部 {len(checks)} 项自检通过")
    print("\n用法（不写任何分区，纯内存引导）：")
    print(f"  fastboot boot {OUT}")

if __name__ == "__main__":
    main()
