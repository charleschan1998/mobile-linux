#!/usr/bin/env python3
"""用禁用显示节点的设备树重建 boot 镜像（内核与 BUZZ ramdisk 不变）"""
import struct, subprocess, hashlib, os

X    = "/home/charleschan/ird_root"
W    = "/mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45"
IMG  = W + "/images/boot-android.img"
DTB  = "/home/charleschan/nodisp.dtb"
OUT  = W + "/images/boot-nodisp.img"
REF  = "/home/charleschan/.local/var/pmbootstrap/cache_git/pmaports/device/downstream/linux-xiaomi-lmi/kona-v2.1-lmi.dtb"

d = open(IMG, "rb").read()
magic, ks, ka, rs, ra, ss, sa, ta, page, hv = struct.unpack_from("<8s9I", d, 0)
koff = page
roff = koff + ((ks + page - 1) // page) * page
doff = roff + ((rs + page - 1) // page) * page
fdt  = d.find(b"\xd0\x0d\xfe\xed", doff)
old_dtb = d[fdt:]
kernel  = d[koff:koff + ks]

ref_bytes = open(REF, "rb").read()
print("header: page=%d hdrv=%d kernel=%d ramdisk=%d" % (page, hv, ks, rs))
print("旧 dtb 长度=%d  参考 dtb 长度=%d" % (len(old_dtb), len(ref_bytes)))
print("旧 dtb 等于参考 dtb ? %s" % (old_dtb[:len(ref_bytes)] == ref_bytes))

print("重新打包 ramdisk …")
cpio = subprocess.run(["bash", "-c", "cd %s && find . -print0 | cpio --null -o -H newc --quiet" % X],
                      capture_output=True)
raw = cpio.stdout
z = subprocess.run(["zstd", "-19", "-T0", "-c"], input=raw, capture_output=True)
ramdisk = z.stdout
print("  cpio %d -> zstd %d  BUZZ 出现 %d 次" % (len(raw), len(ramdisk), raw.count(b"BUZZ")))

hdr = bytearray(d[:page])
struct.pack_into("<I", hdr, 16, len(ramdisk))

def pad(b):
    return b + b"\x00" * ((page - len(b) % page) % page)

bigdtb = open(DTB, "rb").read()
out = bytes(hdr) + pad(kernel) + pad(ramdisk) + bigdtb
out = pad(out)
open(OUT, "wb").write(out)
print("写出 %s  %d 字节" % (OUT, len(out)))

v = struct.unpack_from("<8s9I", out, 0)
k2, r2 = v[1], v[3]
ro2 = page + ((k2 + page - 1) // page) * page
back = subprocess.run(["zstd", "-dc"], input=out[ro2:ro2 + r2], capture_output=True).stdout
print("校验 ramdisk 内 BUZZ 次数: %d" % back.count(b"BUZZ"))
fd2 = out.find(b"\xd0\x0d\xfe\xed", ro2 + r2)
print("校验 dtb 偏移=%d  dtb 长度=%d" % (fd2, len(out) - fd2))
print("校验 kernel sha256=%s" % hashlib.sha256(out[page:page + k2]).hexdigest()[:16])
print("原始 kernel sha256=%s" % hashlib.sha256(kernel).hexdigest()[:16])
