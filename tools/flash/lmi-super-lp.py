#!/usr/bin/env python3
# 解析 Android super 分区的 LP metadata，定位 vendor 并探测其文件系统类型
# 纯只读：不写任何分区，只在内存里算偏移
import struct, sys

DEV = "/dev/sda32"
BS = 512

def fail(msg):
    sys.exit("[FAIL] " + msg)

def main():
    try:
        f = open(DEV, "rb")
    except Exception as e:
        fail("打开 %s 失败: %s" % (DEV, e))

    def rd(off, n):
        f.seek(off)
        d = f.read(n)
        if len(d) != n:
            fail("偏移 %d 读 %d 字节只得到 %d" % (off, n, len(d)))
        return d

    geo = rd(4096, 4096)
    g_magic, g_size, g_csum, meta_max, slot_count, blk_size = struct.unpack_from("<II32sIII", geo, 0)
    print("== geometry @4096 ==")
    print("   magic=0x%08x (期望 0x616c4467) struct=%d meta_max=%d slots=%d blk_size=%d"
          % (g_magic, g_size, meta_max, slot_count, blk_size))
    if g_magic != 0x616c4467:
        fail("不是 LP geometry 魔数")
    if blk_size != 4096 and blk_size != 512:
        print("   [warn] 非常见 logical_block_size")

    # metadata 头部位置不固定（本例有两份 geometry，实测在 12288），扫描定位
    probe = rd(4096, 1024 * 1024)
    idx = probe.find(b"0PLA")
    if idx < 0:
        fail("未在前 1MiB 找到 metadata 魔数 0PLA")
    meta_off = 4096 + idx
    print("   探测到 metadata 头在偏移 %d" % meta_off)
    hdr = rd(meta_off, 128)
    h_magic, major, minor, hsize, hcsum, tsize, tcsum = struct.unpack_from("<IHHI32sI32s", hdr, 0)
    print("== metadata header @%d ==" % meta_off)
    print("   magic=0x%08x (期望 0x414c5030) ver=%d.%d hdr_size=%d tables_size=%d"
          % (h_magic, major, minor, hsize, tsize))
    if h_magic != 0x414c5030:
        fail("metadata 魔数不符")

    def desc(i):
        return struct.unpack_from("<III", hdr, 80 + i * 12)

    p_off, p_num, p_esz = desc(0)
    e_off, e_num, e_esz = desc(1)
    g_off, g_num, g_esz = desc(2)
    b_off, b_num, b_esz = desc(3)
    print("== 表描述符 ==")
    print("   partitions(off=%d num=%d esz=%d)" % (p_off, p_num, p_esz))
    print("   extents   (off=%d num=%d esz=%d)" % (e_off, e_num, e_esz))
    print("   groups    (off=%d num=%d esz=%d)" % (g_off, g_num, g_esz))
    print("   blockdevs (off=%d num=%d esz=%d)" % (b_off, b_num, b_esz))
    if p_num == 0 or p_esz < 40:
        fail("分区表为空或 entry 尺寸异常")

    tbl = meta_off + hsize
    print("   表数据起点 = %d (metadata 头 %d + header_size %d)" % (tbl, meta_off, hsize))
    parts_raw = rd(tbl + p_off, p_num * p_esz)
    exts_raw = rd(tbl + e_off, e_num * e_esz)
    devs_raw = rd(tbl + b_off, b_num * b_esz)

    devs = []
    for i in range(b_num):
        base = i * b_esz
        fls, align, aoff, size = struct.unpack_from("<QIIQ", devs_raw, base)
        pname = devs_raw[base + 24: base + 24 + 36].split(b"\0")[0].decode(errors="replace")
        devs.append((fls, size, pname))
        print("   blkdev[%d] name=%r first_logical_sector=%d size=%d sectors (%.1f GiB)"
              % (i, pname, fls, size, size * BS / 1073741824.0))

    parts = []
    print("== 分区清单 ==")
    for i in range(p_num):
        base = i * p_esz
        name = parts_raw[base: base + 36].split(b"\0")[0].decode(errors="replace")
        attrs, fei, ne, gi = struct.unpack_from("<IIII", parts_raw, base + 36)
        exts = []
        for j in range(ne):
            eb = (fei + j) * e_esz
            ns, tt, td, ts = struct.unpack_from("<QIQI", exts_raw, eb)
            exts.append((ns, tt, td))
        total = sum(x[0] for x in exts)
        parts.append((name, total, exts))
        print("   %-14s %8d sectors (%7.1f MiB)  extents=%d  %s"
              % (name, total, total * BS / 1048576.0, ne,
                 " ".join("[n=%d type=%d @%d]" % x for x in exts)))

    vendor = None
    for name, total, exts in parts:
        if name == "vendor":
            vendor = (name, total, exts)
    if not vendor:
        fail("分区表中没有 vendor")

    name, total, exts = vendor
    print("== vendor 定位 ==")
    print("   总大小 %d sectors = %.1f MiB, %d 个 extent" % (total, total * BS / 1048576.0, len(exts)))
    ns0, tt0, td0 = exts[0]
    candidates = [("target_data 视为绝对 sector", td0 * BS)]
    if devs:
        candidates.append(("first_logical + target_data", (devs[0][0] + td0) * BS))
    chosen = None
    for label, off in candidates:
        try:
            blk = rd(off, 4096)
        except SystemExit:
            print("   %-28s off=%d 读取失败" % (label, off))
            continue
        is_ext4 = blk[0x438:0x43a] == b"\x53\xef"
        is_erofs = blk[1024:1028] == b"\xe2\xe1\xf5\xe0"
        print("   %-28s off=%d (sector %d) ext4=%s erofs=%s"
              % (label, off, off // BS, is_ext4, is_erofs))
        if (is_ext4 or is_erofs) and chosen is None:
            chosen = (label, off, "ext4" if is_ext4 else "erofs")

    if chosen:
        print("== 结论 ==")
        print("   有效偏移: %s -> byte %d (sector %d), 文件系统 %s"
              % (chosen[0], chosen[1], chosen[1] // BS, chosen[2]))
        print("   建议提取命令按此写")
    else:
        print("== 结论 ==")
        print("   [warn] 两种假设都没命中 ext4/erofs 魔数，需改用 dm-linear 方式检查")

    print("== 关键分区尺寸 ==")
    for n2, t2, _ in parts:
        if n2 in ("vendor", "system", "product", "odm", "system_ext", "vendor_dlkm"):
            print("   %-14s %7.1f MiB" % (n2, t2 * BS / 1048576.0))

main()
