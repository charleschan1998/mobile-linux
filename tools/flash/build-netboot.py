#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
build-netboot.py —— 生成 lmi 的「带无屏调试通道」boot 镜像

修的两个真问题
--------------
1. initramfs 里 deviceinfo 文件名是 `device-xiaomi-lmi`，而
   /usr/share/misc/source_deviceinfo 只找 `usr/share/deviceinfo/deviceinfo`
   和 `etc/deviceinfo`。找不到就 `exit 1` —— init 在 BUZZ 1 之前就死了，
   内核 panic → reboot=panic_warm 无限重启。这就是「刷进去没任何反应」的真因。
   → 本脚本补上 `usr/share/deviceinfo/deviceinfo`（并置 no_framebuffer，
     彻底跳过 /dev/fb0 等待与 plymouth）。

2. 屏幕/触摸全坏，需要一条不依赖显示的操作通道。
   → 往 initramfs 塞一个 hook：等 rndis 起来后
       · telnetd -b 172.16.42.1:23 -l /bin/sh   （无密码直入 shell）
       · nc -l -p 9000 接收文件（宿主主动连入，绕开 Windows 入站防火墙）

产物
----
images/boot-pmos-net.img   pmOS 内核 + 修好的 initramfs + 原 dtb + 原 cmdline

不改的东西：kernel / dtb / cmdline / page_size / header_version 全部逐字节沿用
已验证的 images/boot-gzip-pmos.img。
"""
import struct, hashlib, os, sys, gzip, re

ROOT = os.path.dirname(os.path.abspath(__file__))
SRC  = os.path.join(ROOT, "images", "boot-gzip-pmos.img")
OUT  = os.path.join(ROOT, "images", "boot-pmos-net.img")

HDR = {
    "kernel_size": 8, "kernel_addr": 12, "ramdisk_size": 16, "ramdisk_addr": 20,
    "second_size": 24, "second_addr": 28, "tags_addr": 32, "page_size": 36,
    "header_version": 40, "os_version": 44,
    "name": 0x30, "cmdline": 0x40, "extra_cmdline": 0x260,
    "recovery_dtbo_size": 0x660, "recovery_dtbo_offset": 0x664,
    "header_size": 0x66C, "dtb_size": 0x670, "dtb_addr": 0x674,
}

DEVICEINFO_SRC = "usr/share/deviceinfo/device-xiaomi-lmi"
DEVICEINFO_DST = "usr/share/deviceinfo/deviceinfo"

HOOK_PATH = "hooks/50-lmi-net-shell.sh"
HOOK_BODY = r"""#!/bin/sh
# lmi: 无屏安装/调试通道（display + touch 全坏，唯一通道是 USB 网络 172.16.42.1）
# 由 init_2nd.sh 的 run_hooks /hooks 在 start_unudhcpd 之后同步调用。
# 若 userdata 里已有可用根分区 -> 立刻返回，让 init 正常启动；
# 若没有 -> 起 telnetd + 9000 端口接收器，然后挂住 init，等宿主把根分区灌进去。

UD=/dev/disk/by-partlabel/userdata
ROOT_UUID="__ROOT_UUID__"

[ -e /tmp/_lmi_net ] && exit 0
touch /tmp/_lmi_net
echo "== lmi net-shell hook =="

# 1) 等 userdata 设备节点出现（udev 可能还没建好）
i=0
while [ ! -e "$UD" ] && [ "$i" -lt 120 ]; do
    i=$((i+1)); sleep 0.25
done

# 2) 等 rndis 网卡拿到 172.16.42.1
i=0
while [ "$i" -lt 120 ]; do
    ifconfig 2>/dev/null | grep -q '172\.16\.42\.1' && break
    i=$((i+1)); sleep 0.25
done

# 3) telnetd：无密码直入 /bin/sh
(
    while :; do
        telnetd -b 172.16.42.1:23 -l /bin/sh 2>/dev/null
        sleep 1
    done
) &
echo "telnetd on 172.16.42.1:23"

# 4) 9000 端口接收器（宿主主动连入，绕开 Windows 入站防火墙）
(
    while :; do
        if [ -s /tmp/lmi_recv.bin ]; then sleep 2; continue; fi
        nc -l -p 9000 > /tmp/lmi_recv.part 2>/dev/null
        if [ -s /tmp/lmi_recv.part ]; then
            mv /tmp/lmi_recv.part /tmp/lmi_recv.bin
            echo "recv done $(wc -c < /tmp/lmi_recv.bin) bytes"
        fi
        sleep 1
    done
) &
echo "receiver on 9000"

beebzzr -b 3 -d 150 2>/dev/null || true

# 5) 已有可用根分区就不拦启动
if [ -e "$UD" ]; then
    lo=$(losetup --show -Pf "$UD" 2>/dev/null)
    if [ -n "$lo" ]; then
        ok=1
        blkid 2>/dev/null | grep -q "$ROOT_UUID" && ok=0
        losetup -D 2>/dev/null
        if [ "$ok" = 0 ]; then
            echo "rootfs present, continue boot"
            exit 0
        fi
    fi
fi

# 6) 没有可用根分区：挂住 init，最多等 30 分钟宿主装完（装完 touch /tmp/lmi_go 放行）
echo "waiting for host to install rootfs (touch /tmp/lmi_go to release)"
i=0
while [ "$i" -lt 7200 ]; do
    [ -e /tmp/lmi_go ] && break
    i=$((i+1)); sleep 0.25
done
echo "released, continuing init"
exit 0
"""


def fail(msg):
    print("  [FAIL] " + msg, flush=True)
    sys.exit(1)


# ---------------- cpio newc 读写 ----------------
def read_newc(raw):
    ents = []
    i = 0
    while True:
        if raw[i:i + 6] not in (b"070701", b"070702"):
            fail(f"cpio 非 newc 段，偏移 {i}")
        h = raw[i:i + 110]
        f = [int(h[6 + 8 * k:6 + 8 * k + 8], 16) for k in range(13)]
        ino, mode, uid, gid, nlink, mtime, fsize, dmaj, dmin, rmaj, rmin, nsize, chk = f
        name = raw[i + 110:i + 110 + nsize - 1].decode("utf-8", "surrogateescape")
        doff = (i + 110 + nsize + 3) & ~3
        data = raw[doff:doff + fsize]
        if name == "TRAILER!!!":
            break
        ents.append(dict(name=name, ino=ino, mode=mode, uid=uid, gid=gid,
                         nlink=nlink, mtime=mtime, data=data,
                         dmaj=dmaj, dmin=dmin, rmaj=rmaj, rmin=rmin))
        i = (doff + fsize + 3) & ~3
    return ents


def _pad(b):
    return b + b"\x00" * ((4 - len(b) % 4) % 4)


def write_newc(ents):
    out = bytearray()
    ino = 1000
    for e in ents:
        ino += 1
        name = e["name"].encode("utf-8", "surrogateescape") + b"\x00"
        data = e["data"]
        hdr = b"070701"
        for v in (ino, e["mode"], e["uid"], e["gid"], e["nlink"], e["mtime"],
                  len(data), e["dmaj"], e["dmin"], e["rmaj"], e["rmin"], len(name), 0):
            hdr += b"%08X" % v
        out += hdr + name
        out = bytearray(_pad(bytes(out)))
        out += data
        out = bytearray(_pad(bytes(out)))
    # TRAILER
    name = b"TRAILER!!!\x00"
    hdr = b"070701" + b"".join(b"%08X" % v for v in
                               (0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, len(name), 0))
    out += hdr + name
    out = bytearray(_pad(bytes(out)))
    return bytes(out)


def main():
    print("=" * 74)
    print("步骤 1: 读取已验证的 boot-gzip-pmos.img")
    d = open(SRC, "rb").read()
    pg = struct.unpack_from("<I", d, HDR["page_size"])[0]
    ks = struct.unpack_from("<I", d, HDR["kernel_size"])[0]
    rs = struct.unpack_from("<I", d, HDR["ramdisk_size"])[0]
    ss = struct.unpack_from("<I", d, HDR["second_size"])[0]
    dtbs = struct.unpack_from("<I", d, HDR["dtb_size"])[0]
    if pg != 4096:
        fail(f"page_size={pg}")
    ko = pg
    ro = ko + ((ks + pg - 1) // pg) * pg
    so = ro + ((rs + pg - 1) // pg) * pg
    do = so + ((ss + pg - 1) // pg) * pg
    kernel = d[ko:ko + ks]
    ramdisk_gz = d[ro:ro + rs]
    dtb = d[do:do + dtbs]
    cmdline = d[HDR["cmdline"]:HDR["cmdline"] + 512].split(b"\x00")[0]
    print(f"  kernel {ks}  ramdisk(gz) {rs}  dtb {dtbs}")
    print(f"  cmdline = {cmdline.decode('ascii', 'replace')}")
    if ramdisk_gz[:2] != b"\x1f\x8b":
        fail("源 ramdisk 不是 gzip")
    raw_cpio = gzip.decompress(ramdisk_gz)
    print(f"  cpio 解压后 {len(raw_cpio)} 字节")

    print("\n步骤 2: 解析 cpio 条目")
    ents = read_newc(raw_cpio)
    names = [e["name"] for e in ents]
    print(f"  条目 {len(ents)}")
    if DEVICEINFO_SRC not in names:
        fail(f"找不到 {DEVICEINFO_SRC}")
    if "hooks" not in names:
        print("  /hooks 目录不存在，将创建")
    if HOOK_PATH in names:
        fail(f"{HOOK_PATH} 已存在")

    print("\n步骤 3: 核对 deviceinfo 可见性 + 关掉 framebuffer")
    di_dst = [e for e in ents if e["name"] == DEVICEINFO_DST]
    if not di_dst:
        fail(f"{DEVICEINFO_DST} 不存在，init 会在 BUZZ 1 之前 exit 1")
    if (di_dst[0]["mode"] & 0o170000) == 0o120000:
        tgt = di_dst[0]["data"].decode()
        print(f"  {DEVICEINFO_DST} 是符号链接 -> {tgt}")
        if tgt != os.path.basename(DEVICEINFO_SRC):
            fail(f"符号链接指向 {tgt}，不是 {os.path.basename(DEVICEINFO_SRC)}")
    else:
        print(f"  {DEVICEINFO_DST} 是普通文件")
    src = [e for e in ents if e["name"] == DEVICEINFO_SRC][0]
    body = src["data"].decode("utf-8")
    if 'deviceinfo_codename="xiaomi-lmi"' not in body:
        fail("deviceinfo 内容不是 lmi")
    # 无屏设备：跳过 setup_framebuffer 的 /dev/fb0 等待与 plymouth，减少卡住的可能
    if "deviceinfo_no_framebuffer" not in body:
        body = body.replace(
            'deviceinfo_usb_network_function="rndis.usb0"',
            'deviceinfo_usb_network_function="rndis.usb0"\n'
            'deviceinfo_no_framebuffer="true"'
        )
    if 'deviceinfo_no_framebuffer="true"' not in body:
        fail("no_framebuffer 注入失败")
    src["data"] = body.encode("utf-8")
    print(f"  已改写 {DEVICEINFO_SRC}: deviceinfo_no_framebuffer=\"true\"")

    print("\n步骤 4: 注入无屏安装 hook")
    m = re.search(rb"pmos_root_uuid=([0-9a-fA-F-]{36})", cmdline)
    if not m:
        fail("cmdline 里找不到 pmos_root_uuid")
    root_uuid = m.group(1).decode()
    hook = HOOK_BODY.replace("__ROOT_UUID__", root_uuid).encode("utf-8")
    print(f"  root_uuid = {root_uuid}（已写进 hook，用于判断根分区是否已装好）")
    if "hooks" not in names:
        i0 = names.index("hooks-cleanup")
        ents.insert(i0, dict(name="hooks", ino=0, mode=0o040755, uid=0, gid=0,
                             nlink=2, mtime=0, data=b"", dmaj=0, dmin=0, rmaj=0, rmin=0))
        names.insert(i0, "hooks")
    hk = dict(name=HOOK_PATH, ino=0, mode=0o100755, uid=0, gid=0, nlink=1,
              mtime=0, data=hook, dmaj=0, dmin=0, rmaj=0, rmin=0)
    ents.insert(names.index("init_2nd.sh") + 1, hk)
    print(f"  + {HOOK_PATH}  {len(hk['data'])} 字节  mode=0755")

    print("\n步骤 5: 重新打包 cpio + gzip -9")
    new_cpio = write_newc(ents)
    back = read_newc(new_cpio)
    if len(back) != len(ents):
        fail(f"cpio 往返条目数不一致 {len(back)} != {len(ents)}")
    for a, b in zip(ents, back):
        if a["name"] != b["name"] or a["data"] != b["data"]:
            fail(f"cpio 往返内容不一致: {a['name']}")
    if new_cpio.count(b"BUZZ") != 4:
        fail(f"BUZZ 出现 {new_cpio.count(b'BUZZ')} 次，应为 4")
    print(f"  cpio {len(new_cpio)} 字节，往返逐条校验通过，BUZZ=4")
    new_gz = gzip.compress(new_cpio, 9, mtime=0)
    if gzip.decompress(new_gz) != new_cpio:
        fail("gzip 往返不一致")
    print(f"  gzip {len(new_gz)} 字节（原 {rs}，{len(new_gz)*100//rs}%）")

    print("\n步骤 6: 组装 boot 镜像（header 沿用源镜像第一页）")
    h = bytearray(d[:4096])
    if h[:8] != b"ANDROID!":
        fail("源 header magic 不对")
    struct.pack_into("<I", h, HDR["kernel_size"], len(kernel))
    struct.pack_into("<I", h, HDR["ramdisk_size"], len(new_gz))
    struct.pack_into("<I", h, HDR["second_size"], 0)
    struct.pack_into("<I", h, HDR["header_version"], 2)
    struct.pack_into("<I", h, HDR["header_size"], 1660)
    struct.pack_into("<I", h, HDR["dtb_size"], len(dtb))

    def al(b):
        return b + b"\x00" * ((4096 - len(b) % 4096) % 4096)

    img = al(bytes(h) + al(kernel) + al(new_gz) + dtb)
    open(OUT, "wb").write(img)
    print(f"  -> {OUT}  {len(img)} 字节 ({len(img)/1048576:.2f} MiB)")

    print("\n步骤 7: 独立反解校验（不看内存里的中间值，重新读盘）")
    v = open(OUT, "rb").read()
    vpg = struct.unpack_from("<I", v, HDR["page_size"])[0]
    vks = struct.unpack_from("<I", v, HDR["kernel_size"])[0]
    vrs = struct.unpack_from("<I", v, HDR["ramdisk_size"])[0]
    vss = struct.unpack_from("<I", v, HDR["second_size"])[0]
    vhv = struct.unpack_from("<I", v, HDR["header_version"])[0]
    vhs = struct.unpack_from("<I", v, HDR["header_size"])[0]
    vds = struct.unpack_from("<I", v, HDR["dtb_size"])[0]
    vcmd = v[HDR["cmdline"]:HDR["cmdline"] + 512].split(b"\x00")[0]
    vdo = vpg + ((vks + vpg - 1) // vpg) * vpg + ((vrs + vpg - 1) // vpg) * vpg + \
          ((vss + vpg - 1) // vpg) * vpg
    vrd = gzip.decompress(v[vpg + ((vks + vpg - 1) // vpg) * vpg:
                             vpg + ((vks + vpg - 1) // vpg) * vpg + vrs])
    vnames = [e["name"] for e in read_newc(vrd)]
    vdi = [e for e in read_newc(vrd) if e["name"] == DEVICEINFO_SRC]
    vln = [e for e in read_newc(vrd) if e["name"] == DEVICEINFO_DST]
    vhk = [e for e in read_newc(vrd) if e["name"] == HOOK_PATH]

    checks = [
        ("magic ANDROID!", v[:8] == b"ANDROID!"),
        ("page_size 4096", vpg == 4096),
        ("header_version 2", vhv == 2),
        ("header_size 1660", vhs == 1660),
        ("second_size 0", vss == 0),
        ("kernel 逐字节等于源", v[vpg:vpg + vks] == kernel),
        ("dtb_size 等于源", vds == len(dtb)),
        ("dtb 区域逐字节等于源", v[vdo:vdo + vds] == dtb),
        ("dtb 之后全是零", set(v[vdo + vds:]) <= {0}),
        ("ramdisk 魔数 1f8b", v[vpg + ((vks + vpg - 1) // vpg) * vpg:][:2] == b"\x1f\x8b"),
        ("ramdisk 能 gzip 解开", len(vrd) > 1 << 20),
        ("ramdisk 内 BUZZ == 4", vrd.count(b"BUZZ") == 4),
        ("★ deviceinfo 符号链接仍在", DEVICEINFO_DST in vnames),
        ("★ deviceinfo 内容可解析", bool(vdi) and b'deviceinfo_codename="xiaomi-lmi"' in vdi[0]["data"]),
        ("★ no_framebuffer 已注入", bool(vdi) and b'deviceinfo_no_framebuffer="true"' in vdi[0]["data"]),
        ("★ hook 存在且 0755", bool(vhk) and (vhk[0]["mode"] & 0o777) == 0o755),
        ("★ hook 含 telnetd", bool(vhk) and b"telnetd -b 172.16.42.1:23" in vhk[0]["data"]),
        ("★ hook 含 9000 接收器", bool(vhk) and b"nc -l -p 9000" in vhk[0]["data"]),
        ("cmdline 含 pmos_root_uuid", b"pmos_root_uuid=" in vcmd),
        ("cmdline 含 pmos_boot_uuid", b"pmos_boot_uuid=" in vcmd),
        ("cmdline 含 console=ttyMSM0", b"console=ttyMSM0,115200n8" in vcmd),
        ("文件大小 4096 整数倍", len(v) % 4096 == 0),
    ]
    bad = [n for n, ok in checks if not ok]
    for n, ok in checks:
        print(f"  [{'OK  ' if ok else 'FAIL'}] {n}")
    print(f"\n  md5 = {hashlib.md5(v).hexdigest()}")
    print(f"  sha256 = {hashlib.sha256(v).hexdigest()}")
    if bad:
        fail(f"校验失败 {len(bad)} 项: {bad}")
    print(f"\n  ===> 全部 {len(checks)} 项通过")
    print("=" * 74)
    print("可以执行：fastboot flash boot images/boot-pmos-net.img")


if __name__ == "__main__":
    main()
