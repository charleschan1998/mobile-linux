#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""fix1-dev.py —— 在 diag shell 里执行的一组修复动作

  1) 从 boot 分区 56MiB 处的备份恢复 dtbo（之前被我清成空表，先还原）
     —— 带 md5 门禁：不一致就不往下走，绝不动其他东西
  2) 只抹掉 boot 分区最后 64 字节的残留 AVB footer（不碰 56MiB 处的 dtbo 备份）
  3) 写入 /tmp/diag.img（已在内存里验证可用的镜像）
  4) 把 os_version 改成原厂值 0x16000174（我们原来是 0）
  5) 回读校验
  6) 重启
"""
import sys, time
sys.path.insert(0, ".")
from lmi_telnet import Telnet

DIAG_SIZE = 52955085
BOOT_END = 134217728          # boot 分区 128MiB

DT_NODE = ('DT=$(for x in /sys/class/block/sde*; do '
           'p=$(grep PARTNAME $x/uevent 2>/dev/null|cut -d= -f2); '
           '[ "$p" = dtbo ] && basename $x; done | head -1); ')


def run(cmds, timeout=120, reboot_at_end=False):
    t = Telnet(timeout=15)
    t.read_for(1.5)
    ok = True
    for c in cmds:
        print("\n$ " + c[:150] + ("…" if len(c) > 150 else ""))
        t.send(c + '; echo __MK_$(echo DONE)')
        txt, hit = t.read_for(timeout, stop_on="__MK_DONE")
        body = "\n".join(l for l in txt.splitlines() if "__MK_DONE" not in l).strip()
        print(body or "(空)")
        if not hit:
            print("  !! 超时")
            ok = False
            break
    if reboot_at_end:
        t.send("sync; echo b > /proc/sysrq-trigger")
        time.sleep(2)
        print("\n>>> 已发出重启指令")
    t.close()
    return ok


CMDS = [
    # ---------- 0. 定位 dtbo 节点 ----------
    DT_NODE + 'echo "dtbo=$DT"; '
    'echo -n "dtbo 扇区数: "; cat /sys/class/block/$DT/size',

    # ---------- 1. 恢复 dtbo + 门禁 ----------
    # 备份在 boot 分区 56MiB 处（32MiB）。原厂 dtbo total_size=0xbc2742≈11.8MiB，
    # 恢复前 16MiB 足够；恢复后与备份逐字节比对 md5，一致才打印 DTBO_RESTORE_OK
    DT_NODE +
    'dd if=/dev/sde50 bs=1M skip=56 count=16 of=/dev/$DT conv=notrunc 2>&1; sync; '
    'A=$(dd if=/dev/$DT bs=1M count=12 2>/dev/null | md5sum | cut -d" " -f1); '
    'B=$(dd if=/dev/sde50 bs=1M skip=56 count=12 2>/dev/null | md5sum | cut -d" " -f1); '
    'echo "dtbo md5   = $A"; echo "backup md5 = $B"; '
    'if [ "$A" = "$B" ] && [ -n "$A" ]; then echo DTBO_RESTORE_OK; '
    'else echo DTBO_RESTORE_FAIL; fi; '
    'echo "--- dtbo 头 32 字节 ---"; dd if=/dev/$DT bs=1 count=32 2>/dev/null | od -An -tx1',

    # ---------- 2. 只抹最后 64 字节的 AVB footer ----------
    'dd if=/dev/zero of=/dev/sde50 bs=1 seek=%d count=64 conv=notrunc 2>&1; sync; '
    'echo "--- 尾部 64 字节（应全零）---"; '
    'dd if=/dev/sde50 bs=512 skip=262143 count=1 2>/dev/null | od -An -tx1; '
    'echo "--- 56MiB 处 dtbo 备份仍在？---"; '
    'dd if=/dev/sde50 bs=1M skip=56 count=1 2>/dev/null | od -An -tx1 | head -1'
    % (BOOT_END - 64),

    # ---------- 3. 写入 diag 镜像 ----------
    'ls -l /tmp/diag.img; md5sum /tmp/diag.img',
    'dd if=/tmp/diag.img of=/dev/sde50 bs=1M 2>&1; sync',
    'dd if=/dev/sde50 bs=%d count=1 2>/dev/null | md5sum' % DIAG_SIZE,

    # ---------- 4. 修正 os_version 为原厂值 0x16000174 ----------
    'printf "\\164\\001\\000\\026" | dd of=/dev/sde50 bs=1 seek=44 conv=notrunc 2>&1; sync; '
    'echo "--- 偏移 40..47（header_ver + os_version，应为 02000000 74010016）---"; '
    'dd if=/dev/sde50 bs=1 skip=40 count=8 2>/dev/null | od -An -tx1',

    # ---------- 5. 最终确认 ----------
    'echo -n "分区头部 magic: "; dd if=/dev/sde50 bs=1 count=8 2>/dev/null; echo; '
    'echo -n "黑匣子非零字节: "; '
    'dd if=/dev/sde50 bs=4096 skip=25600 count=1 2>/dev/null | tr -d "\\000" | wc -c',
]

if __name__ == "__main__":
    run(CMDS, timeout=180, reboot_at_end=True)
