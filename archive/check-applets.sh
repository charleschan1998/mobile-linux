#!/bin/bash
# 检查 initramfs 里的 busybox / busybox-extras 是否具备 init 用到的全部 applet
set -u
W=/mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45
V=$W/.verify
mkdir -p "$V"

echo "=== 从 ramdisk 抽出 busybox 二进制 ==="
python3 - "$W/images/boot-safe.img" "$V" <<'PY'
import gzip, struct, sys, os
img, outdir = sys.argv[1], sys.argv[2]
d = open(img, "rb").read()
pg = struct.unpack_from("<I", d, 36)[0]
ks = struct.unpack_from("<I", d, 8)[0]
rs = struct.unpack_from("<I", d, 16)[0]
ro = pg + ((ks + pg - 1)//pg)*pg
raw = gzip.decompress(d[ro:ro+rs])
i = 0
want = {"usr/bin/busybox", "usr/bin/busybox-extras"}
found = 0
while True:
    h = raw[i:i+110]
    if raw[i:i+6] not in (b"070701", b"070702"):
        sys.exit("cpio 解析失败")
    f = [int(h[6+8*k:6+8*k+8], 16) for k in range(13)]
    fsize, nsize = f[6], f[11]
    name = raw[i+110:i+110+nsize-1].decode("utf-8", "surrogateescape")
    doff = (i + 110 + nsize + 3) & ~3
    if name in want:
        p = os.path.join(outdir, os.path.basename(name))
        open(p, "wb").write(raw[doff:doff+fsize])
        os.chmod(p, 0o755)
        print(f"  {name}  {fsize} 字节 -> {p}")
        found += 1
    if name == "TRAILER!!!":
        break
    i = (doff + fsize + 3) & ~3
if found < 2:
    sys.exit("!! 没抽到全部 busybox 二进制")
PY

echo "=== applet 检查 ==="
need_main="ash sh chroot mount umount mountpoint mkdir ln echo sleep cat grep sed head cut basename ifconfig pidof blkid e2fsck sync exec"
need_ext="telnetd unudhcpd"
fail=0

for bin in busybox busybox-extras; do
    p="$V/$bin"
    [ -f "$p" ] || { echo "  缺 $p"; fail=1; continue; }
    list=$(qemu-aarch64-static "$p" --list 2>/dev/null)
    if [ -z "$list" ]; then echo "  !! $bin 无法执行（可能动态链接缺库）"; fail=1; continue; fi
    echo "  --- $bin（共 $(echo "$list" | wc -l) 个 applet）---"
    if [ "$bin" = "busybox" ]; then need="$need_main"; else need="$need_ext"; fi
    for a in $need; do
        if echo "$list" | grep -qx "$a"; then
            printf '    OK   %s\n' "$a"
        else
            printf '    MISS %s\n' "$a"; fail=1
        fi
    done
done

echo "=== 结论 ==="
if [ "$fail" = "0" ]; then echo "  全部 applet 齐备"; else echo "  !! 有缺失，见上面 MISS"; fi
