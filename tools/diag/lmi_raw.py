#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""lmi_raw.py —— 原样打印设备回显（不过滤），用于排查短命令输出被吞的问题
用法： python lmi_raw.py "命令" [超时秒]
"""
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lmi_telnet import Telnet

cmd = sys.argv[1]
tmo = float(sys.argv[2]) if len(sys.argv) > 2 else 20.0
t = Telnet(timeout=10)
t.read_for(1.0)
# 拆分标记：回显里是 __END_$(echo MK)__，执行后才变成 __END_MK__，
# 这样回显行不会提前命中结束标记
t.send(cmd + " ; echo __END_$(echo MK)__$?")
txt, hit = t.read_for(tmo, stop_on="__END_MK__")
print("----RAW-START----")
print(txt)
print("----RAW-END---- hit=%s" % hit)
t.close()
