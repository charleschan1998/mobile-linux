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
OUT  = os.path.join(ROOT, "images", "boot-final.img")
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
FINAL_INIT = r'''#!/bin/busybox ash
# ============================================================
# lmi 最终 init：起 USB 调试通道 -> 挂根分区 -> switch_root
# 根分区 UUID 与 cmdline 里的 pmos_root_uuid 一致
# ============================================================
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
ROOT_UUID=5d7553f3-7498-4444-a92f-a06d90bcd5ad

/bin/busybox --install -s 2>/dev/null
/bin/busybox-extras --install -s 2>/dev/null

mkdir -p /proc /sys /dev /dev/pts /tmp /run /newroot /sys/kernel/config
mount -t proc     proc     /proc     2>/dev/null
mount -t sysfs    sysfs    /sys      2>/dev/null
mount -t devtmpfs devtmpfs /dev      2>/dev/null
mkdir -p /dev/pts
mount -t devpts   devpts   /dev/pts  2>/dev/null
mount -t tmpfs    tmpfs    /run      2>/dev/null
mount -t tmpfs    tmpfs    /tmp      2>/dev/null
mount -t configfs none     /sys/kernel/config 2>/dev/null
ln -sf /proc/self/fd /dev/fd 2>/dev/null

echo "[lmi] init start"

# ---------- 1. USB 设备模式（这是无屏机器唯一的通道）----------
UDC=""
n=0
while [ $n -lt 150 ]; do
    for u in /sys/class/udc/*; do
        if [ -e "$u" ]; then UDC=$(basename "$u"); break; fi
    done
    [ -n "$UDC" ] && break
    n=$((n+1)); sleep 0.2
done
echo "[lmi] UDC=${UDC:-none}"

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
if [ -n "$UDC" ]; then echo "$UDC" > "$G/UDC"; fi

n=0
while [ $n -lt 100 ]; do
    ifconfig usb0 >/dev/null 2>&1 && break
    n=$((n+1)); sleep 0.2
done
ifconfig usb0 172.16.42.1 netmask 255.255.255.0 up 2>/dev/null
echo "[lmi] usb0 up"

# DHCP + telnet 兜底通道（switch_root 后由系统自己的 unudhcpd 接管）
( while :; do unudhcpd -i usb0 -s 172.16.42.1 -c 172.16.42.2 2>/dev/null; sleep 2; done ) &
( while :; do telnetd -l /bin/sh 2>/dev/null; sleep 1; done ) &
echo "[lmi] dhcpd + telnetd started"

# ---------- 2. 找根分区 ----------
# 优先用确定性设备号（GPT 顺序固定），再退回 UUID 扫描
DEV=""
n=0
while [ $n -lt 40 ]; do
    if [ -e /dev/sda34 ]; then DEV=/dev/sda34; break; fi
    n=$((n+1)); sleep 0.25
done
if [ -z "$DEV" ]; then
    DEV=$(blkid -U "$ROOT_UUID" 2>/dev/null | head -1)
    echo "[lmi] sda34 不存在，改用 UUID 查找"
fi
echo "[lmi] root dev = ${DEV:-none}"

# ---------- 3. 挂根分区（失败则尝试修复一次）----------
if [ -n "$DEV" ]; then
    if ! mount -t ext4 "$DEV" /newroot 2>/dev/null; then
        echo "[lmi] 挂载失败，尝试 e2fsck -p"
        e2fsck -p "$DEV" >/dev/null 2>&1
        mount -t ext4 "$DEV" /newroot 2>/dev/null
    fi
fi

if mountpoint -q /newroot 2>/dev/null && [ -x /newroot/sbin/init ]; then
    echo "[lmi] root mounted, switching"
    sync
    sleep 2
    exec switch_root /newroot /sbin/init
fi

echo "[lmi] !!! 根分区不可用，停在调试 shell（telnet 172.16.42.1:23）"
while :; do sleep 30; done
'''

def main():
    print("=" * 70)
    print("build-final.py  —— 构建最终启动镜像")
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
    body = FINAL_INIT.encode("utf-8")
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
    ck("init 是最终脚本", b"[lmi] init start" in vinit["data"])
    ck("init 0755", (vinit["mode"] & 0o777) == 0o755)
    ck("init shebang 正确", vinit["data"].startswith(b"#!/bin/busybox ash"))
    ck("含 acm.GS0", b"functions/acm.GS0" in vinit["data"])
    ck("含 rndis.usb0", b"functions/rndis.usb0" in vinit["data"])
    ck("含 telnetd", b"telnetd -l /bin/sh" in vinit["data"])
    ck("含 unudhcpd", b"unudhcpd -i usb0" in vinit["data"])
    ck("含 switch_root", b"switch_root /newroot" in vinit["data"])
    ck("含根 UUID", b"5d7553f3-7498-4444-a92f-a06d90bcd5ad" in vinit["data"])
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
