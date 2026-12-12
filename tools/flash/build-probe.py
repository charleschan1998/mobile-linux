#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
build-probe.py —— 构建 boot-probe.img

目的只有一个：回答「从 boot 分区引导时，内核到底有没有跑起来」。

做法：内核 / dtb / cmdline 逐字节沿用 boot-diag.img（内存引导已验证可用），
只把 init 换成极简探针：
  1. 先挂 proc/sysfs（不依赖 devtmpfs）
  2. 用 /sys/class/block/sde50/dev 拿到主次设备号，mknod 一个块设备节点
     —— 这样即使 devtmpfs 挂不上也能写黑匣子
  3. 立刻往 boot 分区 100MiB 处写一条 "P1"
  4. 再建 USB gadget + telnet（和 diag 一样）
  5. 再写一条 "P2"

判读：
  黑匣子有 P1  -> 内核跑起来了，问题在 gadget/后续
  黑匣子有 P2  -> gadget 也建好了，那 USB 应该能枚举
  黑匣子全零    -> 内核根本没跑，问题在 ABL/AVB，跟 init 无关
"""
import struct, gzip, os, sys, io, hashlib

ROOT = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(ROOT, "images", "boot-diag.img")
OUT = os.path.join(ROOT, "images", "boot-probe.img")

HDR = {"kernel_size": 8, "ramdisk_size": 16, "second_size": 24,
       "page_size": 36, "header_version": 40, "dtb_size": 0x670}

FRBLK = 25600          # 100MiB / 4096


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
        fsize, nsize = f[6], f[11]
        name = raw[i + 110:i + 110 + nsize - 1].decode("utf-8", "surrogateescape")
        doff = (i + 110 + nsize + 3) & ~3
        if name == "TRAILER!!!":
            break
        ents.append(dict(name=name, mode=f[1], uid=f[2], gid=f[3], nlink=f[4],
                         mtime=f[5], data=raw[doff:doff + fsize],
                         dmaj=f[7], dmin=f[8], rmaj=f[9], rmin=f[10]))
        i = (doff + fsize + 3) & ~3
    return ents


def write_newc(ents):
    out = io.BytesIO()
    for e in ents:
        name = e["name"].encode("utf-8", "surrogateescape") + b"\0"
        nsz = len(name)
        if e["name"] == "TRAILER!!!":
            hdr = b"070701" + ("".join("%08X" % v for v in
                    (0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, nsz, 0))).encode()
            out.write(hdr); out.write(name)
            out.write(b"\0" * ((-(110 + nsz)) % 4))
            break
        data = e["data"]
        hdr = b"070701" + ("".join("%08X" % v for v in
                (1, e["mode"], e["uid"], e["gid"], e["nlink"], e["mtime"],
                 len(data), e["dmaj"], e["dmin"], e["rmaj"], e["rmin"],
                 nsz, 0))).encode()
        out.write(hdr); out.write(name)
        out.write(b"\0" * ((-(110 + nsz)) % 4))
        out.write(data)
        out.write(b"\0" * ((-len(data)) % 4))
    return out.getvalue()


PROBE_INIT = r'''#!/bin/busybox ash
# lmi probe init —— 唯一使命：证明内核有没有跑起来
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
/bin/busybox --install -s 2>/dev/null
/bin/busybox-extras --install -s 2>/dev/null

mkdir -p /proc /sys /dev /dev/pts /tmp /run /sys/kernel/config
mount -t proc  proc  /proc 2>/dev/null
mount -t sysfs sysfs /sys  2>/dev/null

# ---- 解析 boot 块设备（不依赖 devtmpfs）----
BB=""
[ -b /dev/sde50 ] && BB=/dev/sde50
if [ -z "$BB" ]; then
    DN=$(cat /sys/class/block/sde50/dev 2>/dev/null)
    MAJ=${DN%%:*}; MIN=${DN##*:}
    if [ -n "$MAJ" ] && [ -n "$MIN" ] && [ "$MAJ" != "$MIN" ]; then
        mknod /tmp/bbdev b "$MAJ" "$MIN" 2>/dev/null
        [ -b /tmp/bbdev ] && BB=/tmp/bbdev
    fi
fi

mark() {
    echo "PROBE $* uptime=$(cat /proc/uptime 2>/dev/null | cut -d' ' -f1)" > /tmp/pm
    if [ -n "$BB" ]; then
        dd if=/tmp/pm of="$BB" bs=4096 seek=25600 conv=notrunc 2>/dev/null
        sync 2>/dev/null
    fi
}

mark "P1-kernel-alive dev=$BB"
echo "===== P1 已写，dev=$BB ====="

# ---- devtmpfs ----
mount -t devtmpfs devtmpfs /dev 2>/dev/null
mount -t devpts   devpts   /dev/pts 2>/dev/null
mount -t tmpfs    tmpfs    /tmp 2>/dev/null
mount -t configfs none     /sys/kernel/config 2>/dev/null
[ -b /dev/sde50 ] && BB=/dev/sde50
mark "P2-devtmpfs-ok"

# ---- USB gadget ----
G=/sys/kernel/config/usb_gadget/lmi
mkdir -p "$G"
echo 0x0525 > "$G/idVendor"  2>/dev/null
echo 0xa4a2 > "$G/idProduct" 2>/dev/null
echo 0x0100 > "$G/bcdDevice" 2>/dev/null
echo 0x0200 > "$G/bcdUSB"    2>/dev/null
mkdir -p "$G/strings/0x409"
echo "lmi0001" > "$G/strings/0x409/serialnumber" 2>/dev/null
echo "lmi"     > "$G/strings/0x409/manufacturer" 2>/dev/null
echo "lmi"     > "$G/strings/0x409/product"      2>/dev/null
mkdir -p "$G/configs/c.1/strings/0x409"
echo "usb"     > "$G/configs/c.1/strings/0x409/configuration" 2>/dev/null
mkdir -p "$G/functions/acm.GS0" "$G/functions/rndis.usb0"
ln -sf "$G/functions/acm.GS0"    "$G/configs/c.1/" 2>/dev/null
ln -sf "$G/functions/rndis.usb0" "$G/configs/c.1/" 2>/dev/null
mark "P3-gadget-built funcs=$(ls $G/functions 2>/dev/null | tr '\n' ',')"

UDC=""
n=0
while [ $n -lt 300 ]; do
    for u in /sys/class/udc/*; do
        [ -e "$u" ] && { UDC=$(basename "$u"); break; }
    done
    [ -n "$UDC" ] && break
    n=$((n+1)); sleep 0.2
done
[ -n "$UDC" ] && echo "$UDC" > "$G/UDC" 2>/dev/null
mark "P4-udc='$UDC' bound='$(cat $G/UDC 2>/dev/null)'"

# ---- 网络 + telnet ----
n=0
while [ $n -lt 150 ]; do
    ifconfig usb0 >/dev/null 2>&1 && break
    n=$((n+1)); sleep 0.2
done
ifconfig usb0 172.16.42.1 netmask 255.255.255.0 up 2>/dev/null
( while :; do telnetd -l /bin/sh 2>/dev/null; sleep 1; done ) &
mark "P5-usb0=$(ifconfig usb0 2>/dev/null | grep -o '172\.16\.42\.1') telnet=started"

n=0
while :; do
    n=$((n+1))
    pidof telnetd >/dev/null 2>&1 || telnetd -l /bin/sh 2>/dev/null
    ifconfig usb0 >/dev/null 2>&1 || ifconfig usb0 172.16.42.1 netmask 255.255.255.0 up 2>/dev/null
    if [ -d "$G" ] && [ -z "$(cat $G/UDC 2>/dev/null)" ]; then
        U=$(basename $(ls -d /sys/class/udc/* 2>/dev/null | head -1) 2>/dev/null)
        [ -n "$U" ] && echo "$U" > "$G/UDC" 2>/dev/null
    fi
    [ $((n % 60)) -eq 0 ] && mark "P6-heartbeat n=$n"
    sleep 1
done
'''


def main():
    print("步骤 1: 读 boot-diag.img")
    d = open(SRC, "rb").read()
    ks = struct.unpack_from("<I", d, HDR["kernel_size"])[0]
    rs = struct.unpack_from("<I", d, HDR["ramdisk_size"])[0]
    ss = struct.unpack_from("<I", d, HDR["second_size"])[0]
    pg = struct.unpack_from("<I", d, HDR["page_size"])[0]
    ds = struct.unpack_from("<I", d, HDR["dtb_size"])[0]

    def al(b):
        return b + b"\0" * ((-len(b)) % pg)

    def pad(n):
        return (n + pg - 1) // pg * pg

    o = pg
    kernel = d[o:o + ks]; o += pad(ks)
    ramdisk = d[o:o + rs]; o += pad(rs)
    second = d[o:o + ss]; o += pad(ss)
    dtb = d[o:o + ds]
    hdr = bytearray(d[:pg])
    print(f"  kernel {ks}  ramdisk {rs}  dtb {ds}  page {pg}")

    print("\n步骤 2: 解 ramdisk")
    raw = gzip.decompress(ramdisk)
    ents = read_newc(raw)
    names = [e["name"] for e in ents]
    print(f"  {len(ents)} 个条目")
    for need in ("init", "usr/bin/busybox", "usr/bin/busybox-extras"):
        if need not in names:
            fail(f"ramdisk 缺 {need}")

    print("\n步骤 3: 换 init")
    for e in ents:
        if e["name"] == "init":
            e["data"] = PROBE_INIT.encode()
            e["mode"] = 0o100755
            print(f"  init {len(e['data'])} 字节")
    if b"P1-kernel-alive" not in PROBE_INIT.encode():
        fail("探针标记缺失")

    print("\n步骤 4: 重打包")
    cpio = write_newc(ents)
    buf = io.BytesIO()
    with gzip.GzipFile(fileobj=buf, mode="wb", compresslevel=9, mtime=0) as gz:
        gz.write(cpio)
    new_rd = buf.getvalue()
    print(f"  cpio {len(cpio)}   gzip {len(new_rd)}")

    print("\n步骤 5: 组装")
    struct.pack_into("<I", hdr, HDR["ramdisk_size"], len(new_rd))
    img = bytes(hdr) + al(kernel) + al(new_rd) + al(second) + al(dtb)
    open(OUT, "wb").write(img)
    md5 = hashlib.md5(img).hexdigest()
    print(f"  {OUT}")
    print(f"  {len(img)} 字节  md5={md5}")

    print("\n步骤 6: 自检")
    v = open(OUT, "rb").read()
    ok = True

    def ck(n, c):
        nonlocal ok
        print(f"  {'OK ' if c else '!! '} {n}")
        if not c:
            ok = False

    ck("ANDROID! 魔数", v[:8] == b"ANDROID!")
    vks = struct.unpack_from("<I", v, HDR["kernel_size"])[0]
    vrs = struct.unpack_from("<I", v, HDR["ramdisk_size"])[0]
    ck("内核未被改动", v[pg:pg + vks] == kernel)
    ck("cmdline 一致", v[64:576] == d[64:576])
    vo = pg + len(al(kernel))
    ck("ramdisk 是 gzip", v[vo:vo + 2] == b"\x1f\x8b")
    vent = read_newc(gzip.decompress(v[vo:vo + vrs]))
    ini = [e for e in vent if e["name"] == "init"]
    ck("init 存在", len(ini) == 1)
    ck("init 是探针版", b"P1-kernel-alive" in ini[0]["data"])
    ck("init 无 CR", b"\r" not in ini[0]["data"])
    ck("含 mknod 兜底", b"mknod /tmp/bbdev" in ini[0]["data"])
    ck("含 telnetd", b"telnetd -l /bin/sh" in ini[0]["data"])
    ck("ramdisk < 分区", len(v) < 128 * 1024 * 1024)

    print("\n" + ("全部通过" if ok else "有失败项"))
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
