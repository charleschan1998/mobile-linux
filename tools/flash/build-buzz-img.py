#!/usr/bin/env python3
"""在 initramfs 里插入震动心跳，重建 boot.img（保持内核/dtb/偏移完全不变）"""
import os, struct, subprocess, hashlib, sys

X = "/home/charleschan/ird_root"
IMG = "/mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45/images/boot-android.img"
OUT = "/mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45/images/boot-buzz.img"

BUZZ = 'beebzzr -b {n} -d {d} 2>/dev/null || true\necho "[pmOS-rd] BUZZ {n}"\n'

def patch(path, inserts):
    s = open(path, encoding="utf-8").read()
    if "BUZZ" in s:
        print("  already patched:", path); return
    for anchor, n, d in inserts:
        i = s.find(anchor)
        if i < 0:
            print("  ANCHOR MISSING:", anchor, path); sys.exit(1)
        e = s.find("\n", i) + 1
        s = s[:e] + BUZZ.format(n=n, d=d) + s[e:]
    open(path, "w", encoding="utf-8").write(s)
    print("  patched:", path)

print("=== 打补丁 ===")
patch(f"{X}/init", [("setup_log", 1, 800), ("start_unudhcpd", 2, 350), ("mount_subpartitions", 3, 350)])

s = open(f"{X}/init_2nd.sh", encoding="utf-8").read()
if "BUZZ 4" not in s:
    i = s.find("switch_root")
    if i < 0:
        print("  no switch_root"); sys.exit(1)
    line_start = s.rfind("\n", 0, i) + 1
    s = s[:line_start] + BUZZ.format(n=4, d=350) + s[line_start:]
    open(f"{X}/init_2nd.sh", "w", encoding="utf-8").write(s)
    print("  patched: init_2nd.sh")

print("=== 重新打包 ramdisk ===")
cpio = subprocess.run(
    ["bash", "-c", f"cd {X} && find . -print0 | cpio --null -o -H newc --quiet"],
    capture_output=True)
if cpio.returncode != 0:
    print("cpio failed:", cpio.stderr.decode()[:400]); sys.exit(1)
raw = cpio.stdout
z = subprocess.run(["zstd", "-19", "-T0", "-c"], input=raw, capture_output=True)
ramdisk = z.stdout
print(f"  cpio {len(raw)} -> zstd {len(ramdisk)}")
if b"BUZZ" not in raw:
    print("  ERROR: 补丁没进包"); sys.exit(1)

print("=== 重建 boot.img ===")
d = open(IMG, "rb").read()
magic, ksize, kaddr, rsize, raddr, ssize, saddr, taddr, page, hdrv = struct.unpack_from("<8s9I", d, 0)
koff = page
roff = koff + ((ksize + page - 1) // page) * page
doff = roff + ((rsize + page - 1) // page) * page
fdt = d.find(b"\xd0\x0d\xfe\xed", doff)
dtb = d[fdt:]
kernel = d[koff:koff + ksize]
print(f"  kernel {len(kernel)}  ramdisk {len(ramdisk)}  dtb {len(dtb)}  page {page}  hdrv {hdrv}")
print(f"  kernel sha256 {hashlib.sha256(kernel).hexdigest()[:16]}")

hdr = bytearray(d[:page])
struct.pack_into("<I", hdr, 16, len(ramdisk))   # ramdisk_size

def pad(b):
    return b + b"\x00" * ((page - len(b) % page) % page)

out = bytes(hdr) + pad(kernel) + pad(ramdisk) + dtb
out = pad(out)
open(OUT, "wb").write(out)
print(f"  写出 {OUT}  {len(out)} 字节")

# 校验：解出新 ramdisk 检查 BUZZ
v = struct.unpack_from("<8s9I", out, 0)
k2, r2 = v[1], v[3]
ro = page + ((k2 + page - 1)//page)*page
rd = out[ro:ro+r2]
back = subprocess.run(["zstd", "-dc"], input=rd, capture_output=True).stdout
print("  校验 BUZZ 出现次数:", back.count(b"BUZZ"))
