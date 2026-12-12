#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
build-safe2.py —— 构建 boot-safe2.img：带「黑匣子」的安全版

和前两版的核心区别：
  1. 黑匣子：每走一步就把进度写到 boot 分区尾部（100MiB 偏移处，
     镜像本身只有 52MiB，那块区域 ABL 根本不读）。不需要挂载任何分区，
     所以即使 init 在挂 rootfs 时挂死，也能留下最后一步的记录。
  2. 修掉真 bug：.lmi-setup.sh 原来只在 ramdisk 里，init 却去
     /newroot/.lmi-setup.sh 找 —— 现在先 cp 过去再 chroot。
  3. UDC 等待从 30s 放宽到 60s，并且主循环里发现 UDC 未绑定会自动重绑。
  4. 主循环每 30s 写一次心跳，用来区分「活着但没 USB」和「彻底死了」。

ramdisk 的其它内容（busybox / .lmi-setup.sh / 软链）全部沿用 boot-safe.img，
保证和已验证过的 diag 环境一致，只换 init。
"""
import struct, gzip, os, sys, hashlib, io

ROOT = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(ROOT, "images", "boot-safe.img")
OUT = os.path.join(ROOT, "images", "boot-safe2.img")

HDR = {"kernel_size": 8, "ramdisk_size": 16, "second_size": 24,
       "page_size": 36, "header_version": 40, "dtb_size": 0x670}

# boot 分区 128MiB，镜像 52MiB，黑匣子放 100MiB 处（= 4096*25600）
FR_BLK = 25600


def fail(msg):
    print(f"\n!!! 失败: {msg}")
    sys.exit(1)


def read_newc(raw):
    ents, i = [], 0
    while i + 110 <= len(raw):
        if raw[i:i + 6] not in (b"070701", b"070702"):
            break
        h = raw[i:i + 110]
        f = [int(h[6 + 8 * k:6 + 8 * k + 8], 16) for k in range(13)]
        ino, mode, uid, gid, nlink, mtime, fsize = f[0], f[1], f[2], f[3], f[4], f[5], f[6]
        dmaj, dmin, rmaj, rmin, nsize = f[7], f[8], f[9], f[10], f[11]
        name = raw[i + 110:i + 110 + nsize - 1].decode("utf-8", "surrogateescape")
        doff = (i + 110 + nsize + 3) & ~3
        if name == "TRAILER!!!":
            break
        ents.append(dict(name=name, mode=mode, uid=uid, gid=gid, nlink=nlink,
                         mtime=mtime, data=raw[doff:doff + fsize],
                         dmaj=dmaj, dmin=dmin, rmaj=rmaj, rmin=rmin, ino=ino))
        i = (doff + fsize + 3) & ~3
    return ents


def write_newc(ents):
    out, ino = io.BytesIO(), 100
    for e in ents:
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


SAFE2_INIT = r'''#!/bin/busybox ash
# ============================================================
# lmi safe2 init —— 带黑匣子，永不放弃 USB
#   黑匣子：每步写到 boot 分区 100MiB 处（镜像之外，ABL 不读）
#   读回： dd if=/dev/sde50 bs=4096 skip=25600 count=1 | strings
# ============================================================
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
ROOT_UUID=5d7553f3-7498-4444-a92f-a06d90bcd5ad
NR=/newroot
FR=/dev/sde50
FRBLK=25600
FRLOG=/fr.log
G=/sys/kernel/config/usb_gadget/lmi

fr() {
    echo "$(cat /proc/uptime 2>/dev/null) | $*" >> "$FRLOG" 2>/dev/null
    dd if="$FRLOG" of="$FR" bs=4096 seek=$FRBLK conv=notrunc 2>/dev/null
    sync 2>/dev/null
}

: > "$FRLOG"

# ---------- 0. 装 applet + 挂 devtmpfs（黑匣子依赖 /dev/sde50）----------
/bin/busybox --install -s 2>/dev/null
/bin/busybox-extras --install -s 2>/dev/null
mkdir -p /proc /sys /dev /dev/pts /tmp /run "$NR" /sys/kernel/config
mount -t devtmpfs devtmpfs /dev 2>/dev/null
fr "S00 init alive, devtmpfs=$([ -e /dev/null ] && echo ok || echo no), sde50=$([ -e $FR ] && echo ok || echo no)"

mount -t proc     proc     /proc              2>/dev/null
mount -t sysfs    sysfs    /sys               2>/dev/null
mkdir -p /dev/pts
mount -t devpts   devpts   /dev/pts           2>/dev/null
mount -t tmpfs    tmpfs    /run               2>/dev/null
mount -t tmpfs    tmpfs    /tmp               2>/dev/null
mount -t configfs none     /sys/kernel/config 2>/dev/null
fr "S01 pseudo fs ok, configfs=$([ -d /sys/kernel/config/usb_gadget ] && echo ok || echo no)"

# ---------- 1. 电量 ----------
BATT=""
for b in /sys/class/power_supply/*; do
    [ -r "$b/capacity" ] && BATT="$BATT $(basename "$b")=$(cat "$b/capacity" 2>/dev/null)%"
done
fr "S02 battery:$BATT"

# ---------- 2. 等 UDC（放宽到 60s）----------
UDC=""
n=0
while [ $n -lt 300 ]; do
    for u in /sys/class/udc/*; do
        [ -e "$u" ] && { UDC=$(basename "$u"); break; }
    done
    [ -n "$UDC" ] && break
    n=$((n+1)); sleep 0.2
done
fr "S03 UDC='${UDC}' waited=$((n*2))ds"

# ---------- 3. 建 USB 复合设备 ----------
mkdir -p "$G"
echo 0x0525 > "$G/idVendor"      2>/dev/null
echo 0xa4a2 > "$G/idProduct"     2>/dev/null
echo 0x0100 > "$G/bcdDevice"     2>/dev/null
echo 0x0200 > "$G/bcdUSB"        2>/dev/null
mkdir -p "$G/strings/0x409"
echo "lmi0001" > "$G/strings/0x409/serialnumber" 2>/dev/null
echo "lmi"     > "$G/strings/0x409/manufacturer" 2>/dev/null
echo "lmi"     > "$G/strings/0x409/product"      2>/dev/null
mkdir -p "$G/configs/c.1/strings/0x409"
echo "usb"     > "$G/configs/c.1/strings/0x409/configuration" 2>/dev/null
mkdir -p "$G/functions/acm.GS0" "$G/functions/rndis.usb0"
ln -sf "$G/functions/acm.GS0"    "$G/configs/c.1/" 2>/dev/null
ln -sf "$G/functions/rndis.usb0" "$G/configs/c.1/" 2>/dev/null
fr "S04 gadget built: funcs=$(ls $G/functions 2>/dev/null | tr '\n' ',')"

if [ -n "$UDC" ]; then
    echo "$UDC" > "$G/UDC" 2>/dev/null
    fr "S05 UDC bind -> $(cat $G/UDC 2>/dev/null), state=$(cat /sys/class/udc/*/state 2>/dev/null)"
else
    fr "S05 !!! UDC 为空，gadget 无法绑定（USB 不会枚举）"
fi

# ---------- 4. usb0 地址 + DHCP + telnet ----------
n=0
while [ $n -lt 150 ]; do
    ifconfig usb0 >/dev/null 2>&1 && break
    n=$((n+1)); sleep 0.2
done
ifconfig usb0 172.16.42.1 netmask 255.255.255.0 up 2>/dev/null
fr "S06 usb0: $(ifconfig usb0 2>/dev/null | grep -o '172\.16\.42\.1') waited=$((n*2))ds"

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
fr "S07 dhcp+telnet started"

# ---------- 5. 找根分区 ----------
DEV=""
n=0
while [ $n -lt 40 ]; do
    [ -e /dev/sda34 ] && { DEV=/dev/sda34; break; }
    n=$((n+1)); sleep 0.25
done
[ -z "$DEV" ] && DEV=$(blkid -U "$ROOT_UUID" 2>/dev/null | head -1)
fr "S08 rootdev='${DEV}'"

# ---------- 6. 挂根分区 ----------
if [ -n "$DEV" ]; then
    mount -t ext4 "$DEV" "$NR" 2>/dev/null
    if ! mountpoint -q "$NR" 2>/dev/null; then
        fr "S09 mount 第一次失败，等 2s 重试"
        sleep 2
        mount -t ext4 "$DEV" "$NR" 2>/dev/null
    fi
fi
if mountpoint -q "$NR" 2>/dev/null; then
    fr "S09 root mounted: $(ls $NR 2>/dev/null | tr '\n' ' ')"
else
    fr "S09 !!! root 挂不上，停在 telnet shell"
    while :; do sleep 30; done
fi

# ---------- 7. chroot 落盘配置（修掉 .lmi-setup.sh 没拷过去的 bug）----------
cp /.lmi-setup.sh "$NR/.lmi-setup.sh" 2>/dev/null
chmod 755 "$NR/.lmi-setup.sh" 2>/dev/null
for d in dev proc sys run tmp; do
    [ -d "$NR/$d" ] || mkdir -p "$NR/$d" 2>/dev/null
    mount --bind "/$d" "$NR/$d" 2>/dev/null
done
mkdir -p "$NR/dev/pts" 2>/dev/null
mount --bind /dev/pts "$NR/dev/pts" 2>/dev/null
fr "S10 bind mounts ok, setup=$([ -x $NR/.lmi-setup.sh ] && echo ok || echo MISSING)"

if [ -x "$NR/.lmi-setup.sh" ]; then
    chroot "$NR" /.lmi-setup.sh >> "$FRLOG" 2>&1
    fr "S11 setup done rc=$?"
else
    fr "S11 !!! 没有 $NR/.lmi-setup.sh，跳过"
fi

cp "$FRLOG" "$NR/lmi-boot.log" 2>/dev/null
fr "S12 ready: ssh 22 / telnet 23 @ 172.16.42.1"

# ---------- 8. 主循环：生命线 + UDC 看门狗 + 心跳 ----------
n=0
while :; do
    n=$((n+1))
    if ! pidof telnetd >/dev/null 2>&1; then
        telnetd -l /bin/sh 2>/dev/null
    fi
    if ! ifconfig usb0 >/dev/null 2>&1; then
        ifconfig usb0 172.16.42.1 netmask 255.255.255.0 up 2>/dev/null
    fi
    # UDC 掉了（suspend / reset）就重绑
    if [ -d "$G" ] && [ "$(cat $G/UDC 2>/dev/null)" = "" ]; then
        U=$(basename $(ls -d /sys/class/udc/* 2>/dev/null | head -1) 2>/dev/null)
        [ -n "$U" ] && echo "$U" > "$G/UDC" 2>/dev/null
        fr "S13 UDC 掉了，重绑 -> ${U:-none}"
    fi
    if [ $((n % 3)) -eq 0 ]; then
        fr "S14 heartbeat n=$n udc=$(cat $G/UDC 2>/dev/null) telnet=$(pidof telnetd >/dev/null 2>&1 && echo up || echo down)"
    fi
    sleep 10
done
'''


def main():
    print("=" * 70)
    print("build-safe2.py —— 带黑匣子的安全版")
    print("=" * 70)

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
    kernel = d[o:o + ks]; o += A(ks)
    ramdisk = d[o:o + rs]; o += A(rs)
    second = d[o:o + ss]; o += A(ss)
    dtb = d[o:o + ds]
    header = d[:pg]
    print(f"\n[1] 源 boot-safe.img: kernel={ks} ramdisk={rs} dtb={ds}")

    raw = gzip.decompress(ramdisk)
    ents = read_newc(raw)
    names = [e["name"] for e in ents]
    print(f"[2] ramdisk 条目 {len(ents)}，沿用除 init 之外的全部内容")

    for need in ("usr/bin/busybox", ".lmi-setup.sh", "bin", "sbin"):
        if need not in names:
            fail(f"源 ramdisk 缺 {need}")

    body = SAFE2_INIT.encode("utf-8")
    old = [e for e in ents if e["name"] == "init"][0]
    new_init = dict(old)
    new_init["data"] = body
    new_init["mode"] = 0o100755
    ents[names.index("init")] = new_init
    print(f"[3] init {len(old['data'])} -> {len(body)} 字节")

    cpio = write_newc(ents)
    buf = io.BytesIO()
    with gzip.GzipFile(fileobj=buf, mode="wb", compresslevel=9, mtime=0) as gz:
        gz.write(cpio)
    new_rd = buf.getvalue()
    print(f"[4] cpio {len(cpio)} -> gzip {len(new_rd)}")

    h = bytearray(header)
    struct.pack_into("<I", h, HDR["ramdisk_size"], len(new_rd))
    al = lambda b: b + b"\0" * ((-len(b)) % pg)
    img = al(bytes(h)) + al(kernel) + al(new_rd) + al(second) + dtb
    open(OUT, "wb").write(img)
    md5 = hashlib.md5(img).hexdigest()
    print(f"[5] {OUT}\n    {len(img)} 字节  md5={md5}")

    print("\n[6] 自检")
    v = open(OUT, "rb").read()
    vrs = struct.unpack_from("<I", v, HDR["ramdisk_size"])[0]
    vo = pg + A(ks)
    vraw = gzip.decompress(v[vo:vo + vrs])
    vent = read_newc(vraw)
    vinit = [e for e in vent if e["name"] == "init"][0]["data"]
    checks = [
        ("magic", v[:8] == b"ANDROID!"),
        ("page=4096", struct.unpack_from("<I", v, 36)[0] == 4096),
        ("header_version=2", struct.unpack_from("<I", v, 40)[0] == 2),
        ("kernel 逐字节等于源", v[pg:pg + ks] == kernel),
        ("ramdisk 是 gzip", v[vo:vo + 2] == b"\x1f\x8b"),
        ("dtb 逐字节等于源", v[vo + A(vrs) + A(ss):vo + A(vrs) + A(ss) + ds] == dtb),
        ("cmdline 未变", v[0x40:0x240] == header[0x40:0x240]),
        ("init 0755", ([e for e in vent if e["name"] == "init"][0]["mode"] & 0o777) == 0o755),
        ("init shebang", vinit.startswith(b"#!/bin/busybox ash")),
        ("无 CR", b"\r" not in vinit),
        ("无 NUL", b"\x00" not in vinit),
        ("含黑匣子", b"FRBLK=25600" in vinit),
        ("黑匣子先于挂载", vinit.find(b"S00 init alive") < vinit.find(b"mount -t proc")),
        ("含 cp .lmi-setup.sh", b'cp /.lmi-setup.sh "$NR/.lmi-setup.sh"' in vinit),
        ("含 rndis", b"functions/rndis.usb0" in vinit),
        ("含 acm", b"functions/acm.GS0" in vinit),
        ("含 telnetd", b"telnetd -l /bin/sh" in vinit),
        ("udhcpd 无 -l", b"udhcpd -f -l" not in vinit),
        ("含 UDC 重绑看门狗", b"UDC \xe6\x8e\x89\xe4\xba\x86\xef\xbc\x8c\xe9\x87\x8d\xe7\xbb\x91" in vinit),
        ("含心跳", b"heartbeat" in vinit),
        ("永不 switch_root", b"switch_root" not in vinit),
        ("busybox 仍在", any(e["name"] == "usr/bin/busybox" for e in vent)),
        ("setup 脚本仍在", any(e["name"] == ".lmi-setup.sh" for e in vent)),
    ]
    ok = True
    for name, cond in checks:
        print(f"  [{'OK' if cond else '!!'}] {name}")
        if not cond:
            ok = False
    if not ok:
        fail("自检未通过")

    open(OUT + ".md5", "wb").write(f"{md5}  {len(img)}\n".encode())
    print(f"\n全部 {len(checks)} 项自检通过")
    print(f"黑匣子读回方式：dd if=/dev/sde50 bs=4096 skip={FR_BLK} count=1 | strings")


if __name__ == "__main__":
    main()
