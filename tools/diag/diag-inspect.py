#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
diag-inspect.py —— 连上 diag initramfs 的 telnet，把「上次引导为什么死」的证据全捞出来。

全部只读：
  - /proc/cmdline            实际生效的 cmdline（ABL 可能改写）
  - /sys/fs/pstore/*         ramoops 里上一次引导的 console 日志 ← 最关键
  - /proc/last_kmsg          老内核的等价物
  - /proc/partitions         分区表真相
  - boot 分区 md5            验证 boot-safe.img 到底有没有真的写进去
  - 电池电压/容量            排除掉压
"""
import sys, os, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lmi_telnet import Telnet

BOOT_IMG = os.path.join(os.path.dirname(os.path.abspath(__file__)), "images", "boot-safe.img")
WANT_MD5 = "feb07063bd5e5aec52dc9d0c5bd4e5a6"


def run(t, cmd, timeout=25, marker_base="__DIAG"):
    marker = "%s_%d__" % (marker_base, int(time.time() * 1000) % 100000)
    print("\n$ " + cmd)
    t.send("%s ; echo %s" % (cmd, marker))
    txt, hit = t.read_for(timeout, stop_on=marker)
    lines = txt.splitlines()
    if lines and cmd[:18] in lines[0]:
        lines = lines[1:]
    body = "\n".join(l for l in lines if marker not in l)
    print(body.rstrip() or "(无输出)")
    if not hit:
        print("  !! 超时未看到结束标记")
    return hit


def main():
    sz = os.path.getsize(BOOT_IMG) if os.path.exists(BOOT_IMG) else 0
    print("=" * 66)
    print(" diag-inspect  目标 boot-safe.img %d 字节 md5=%s" % (sz, WANT_MD5))
    print("=" * 66)

    t = Telnet(timeout=10)
    banner, _ = t.read_for(1.5)
    if banner.strip():
        print("--- 横幅 ---")
        print(banner.strip()[:400])

    # 1) 内核真的起来了吗
    run(t, "uname -a")
    run(t, "cat /proc/cmdline")

    # 2) 电池
    run(t, "for f in /sys/class/power_supply/*; do echo \"$f\"; cat $f/type 2>/dev/null; "
           "cat $f/capacity 2>/dev/null; cat $f/voltage_now 2>/dev/null; done")

    # 3) 分区表真相
    run(t, "cat /proc/partitions")

    # 4) boot 分区里到底是什么
    print("\n" + "=" * 66)
    print(" 关键：boot 分区内容 vs boot-safe.img")
    print("=" * 66)
    dev = None
    for cand in ("/dev/sde50", "/dev/block/sde50", "/dev/block/by-name/boot"):
        marker = "__EX_%d__" % (int(time.time() * 1000) % 100000)
        t.send("[ -e %s ] && echo FOUND_%s ; echo %s" % (cand, cand.replace("/", "_"), marker))
        txt, _ = t.read_for(8, stop_on=marker)
        if "FOUND_" in txt:
            dev = cand
            break
    print("  boot 设备节点 = %s" % (dev or "没找到"))
    if dev:
        run(t, "dd if=%s bs=%d count=1 2>/dev/null | md5sum" % (dev, sz), timeout=90)
        run(t, "dd if=%s bs=4096 count=4 2>/dev/null | od -c | head -4" % dev)
    print("  期望 md5 = %s" % WANT_MD5)

    # 5) 上一次引导的死因
    print("\n" + "=" * 66)
    print(" 上一次引导的日志（ramoops / last_kmsg）")
    print("=" * 66)
    run(t, "ls -l /sys/fs/pstore/ 2>&1")
    run(t, "cat /sys/fs/pstore/console-ramoops-0 2>/dev/null | tail -60", timeout=40)
    run(t, "cat /sys/fs/pstore/dmesg-ramoops-0 2>/dev/null | tail -40", timeout=40)
    run(t, "cat /proc/last_kmsg 2>/dev/null | tail -60", timeout=40)

    # 6) 现在这台的 dmesg 尾部
    run(t, "dmesg | tail -30", timeout=30)

    t.close()
    print("\n" + "=" * 66)
    print(" 采集完成")
    print("=" * 66)


if __name__ == "__main__":
    main()
