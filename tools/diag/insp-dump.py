#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""insp-dump.py —— 只读诊断：把分区引导失败的所有可疑证据一次取全

不写任何分区。
"""
import sys
sys.path.insert(0, ".")
from lmi_telnet import Telnet

CMDS = [
    # ---------- 1. 分区名映射 ----------
    ("分区表（只列关键项）",
     'for x in /sys/class/block/sde*; do n=$(basename $x); '
     'p=$(grep PARTNAME $x/uevent 2>/dev/null | cut -d= -f2); '
     'sz=$(cat $x/size 2>/dev/null); echo "$n $p $sz"; done'),

    # ---------- 2. misc 分区（最可疑：残留引导命令会劫持每次开机）----------
    ("misc 分区内容（前 2KB，可打印字符）",
     'M=$(for x in /sys/class/block/sde*; do p=$(grep PARTNAME $x/uevent 2>/dev/null|cut -d= -f2); '
     '[ "$p" = misc ] && basename $x; done | head -1); echo "misc -> $M"; '
     'dd if=/dev/$M bs=1 count=2048 2>/dev/null | strings | head -30'),

    ("misc 前 64 字节原始",
     'M=$(for x in /sys/class/block/sde*; do p=$(grep PARTNAME $x/uevent 2>/dev/null|cut -d= -f2); '
     '[ "$p" = misc ] && basename $x; done | head -1); '
     'dd if=/dev/$M bs=1 count=64 2>/dev/null | od -An -tx1'),

    # ---------- 3. boot 分区尾部 AVB footer 现状 ----------
    ("boot 分区最后 64 字节（AVB footer）",
     'dd if=/dev/sde50 bs=512 skip=$((262144-1)) count=1 2>/dev/null | od -An -tx1'),

    # ---------- 4. 黑匣子 ----------
    ("黑匣子 100MiB 处非零字节数",
     "dd if=/dev/sde50 bs=4096 skip=25600 count=1 2>/dev/null | tr -d '\\000' | wc -c"),

    # ---------- 5. 当前内核拿到的 cmdline ----------
    ("/proc/cmdline（fastboot boot 路径）", "cat /proc/cmdline"),

    # ---------- 6. dtbo / vbmeta 现状 ----------
    ("dtbo 头 32 字节", 'D=$(for x in /sys/class/block/sde*; do p=$(grep PARTNAME $x/uevent 2>/dev/null|cut -d= -f2); '
     '[ "$p" = dtbo ] && basename $x; done | head -1); echo "dtbo -> $D"; '
     'dd if=/dev/$D bs=1 count=32 2>/dev/null | od -An -tx1'),
    ("vbmeta 头 136 字节", 'V=$(for x in /sys/class/block/sde*; do p=$(grep PARTNAME $x/uevent 2>/dev/null|cut -d= -f2); '
     '[ "$p" = vbmeta ] && basename $x; done | head -1); echo "vbmeta -> $V"; '
     'dd if=/dev/$V bs=1 count=136 2>/dev/null | od -An -tx1'),

    # ---------- 7. 设备信息 ----------
    ("电量 / 温度", "cat /sys/class/power_supply/*/capacity 2>/dev/null; "
     "cat /sys/class/power_supply/*/voltage_now 2>/dev/null"),
    ("内存", "head -3 /proc/meminfo"),
]


def run(cmds, timeout=60):
    t = Telnet(timeout=15)
    t.read_for(1.5)
    for title, c in cmds:
        print("\n" + "=" * 68)
        print("## " + title)
        print("=" * 68)
        t.send(c + '; echo __MK_$(echo DONE)')
        txt, hit = t.read_for(timeout, stop_on="__MK_DONE")
        lines = [l for l in txt.splitlines() if "__MK_DONE" not in l]
        body = "\n".join(lines).strip()
        print(body or "(空)")
        if not hit:
            print("  !! 超时")
            break
    t.close()


if __name__ == "__main__":
    run(CMDS)
