#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""bb-dump.py —— 通过 telnet 读取 boot 分区 100MiB 处的黑匣子"""
import sys
sys.path.insert(0, ".")
from lmi_telnet import Telnet

CMDS = [
    "cat /sys/class/block/sde50/uevent 2>&1 | head -4",
    "dd if=/dev/sde50 bs=4096 skip=25600 count=1 2>/dev/null | strings | head -40",
    "dd if=/dev/sde50 bs=4096 skip=25601 count=1 2>/dev/null | strings | head -40",
]


def run(cmds, timeout=60):
    t = Telnet(timeout=15)
    t.read_for(1.5)
    for c in cmds:
        print("\n$ " + c)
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
