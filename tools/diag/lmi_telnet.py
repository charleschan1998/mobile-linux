#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
lmi-telnet.py —— 通过 USB 网络 telnet 到 lmi 的 initramfs shell（172.16.42.1:23）

为什么需要它：手机屏幕和触摸都坏了，pmOS initramfs 的 hook 会起
`telnetd -b 172.16.42.1:23 -l /bin/sh`，这是唯一能看到/操作设备的通道。
Windows 没装 telnet 客户端，Python 3.13 又删了 telnetlib，所以这里手写一个
最小 telnet 客户端：只做选项拒绝（WONT/DONT），够 busybox telnetd 用。

用法：
  python3 lmi-telnet.py probe                     只连接，打印横幅
  python3 lmi-telnet.py run "cmd1" "cmd2" ...     依次执行，打印输出
  python3 lmi-telnet.py run --timeout 600 "cmd"   长命令（如 dd）
"""
import socket, sys, time, os

HOST = "172.16.42.1"
PORT = 23
IAC, DONT, DO, WONT, WILL = 255, 254, 253, 252, 251
SB, SE = 250, 240


class Telnet:
    def __init__(self, host=HOST, port=PORT, timeout=15):
        self.s = socket.create_connection((host, port), timeout=timeout)
        self.s.settimeout(0.3)
        self.buf = b""

    # ---- 读：剥离 IAC 并拒绝所有选项 ----
    def _read_once(self):
        try:
            d = self.s.recv(65536)
        except socket.timeout:
            return b""
        except OSError:
            return b""
        if not d:
            return None
        return d

    def _strip(self, data):
        out = bytearray()
        i = 0
        while i < len(data):
            b = data[i]
            if b != IAC:
                out.append(b)
                i += 1
                continue
            if i + 1 >= len(data):
                break
            cmd = data[i + 1]
            if cmd in (WILL, WONT, DO, DONT):
                if i + 2 >= len(data):
                    break
                opt = data[i + 2]
                if cmd == DO:
                    self.s.sendall(bytes([IAC, WONT, opt]))
                elif cmd == WILL:
                    self.s.sendall(bytes([IAC, DONT, opt]))
                i += 3
            elif cmd == SB:
                j = data.find(bytes([IAC, SE]), i + 2)
                i = (j + 2) if j >= 0 else len(data)
            elif cmd == IAC:
                out.append(IAC)
                i += 2
            else:
                i += 2
        return bytes(out)

    def read_for(self, seconds, stop_on=None, quiet=True):
        """在 seconds 秒内持续读，返回 (文本, 是否命中 stop_on)"""
        end = time.time() + seconds
        text = b""
        while time.time() < end:
            d = self._read_once()
            if d is None:
                break
            if d:
                text += self._strip(d)
                if stop_on and stop_on.encode() in text:
                    return text.decode("utf-8", "replace"), True
        return text.decode("utf-8", "replace"), bool(stop_on and stop_on.encode() in text)

    def send(self, line):
        self.s.sendall(line.encode() + b"\n")

    def close(self):
        try:
            self.s.close()
        except Exception:
            pass


def probe():
    print(f"连接 {HOST}:{PORT} ...")
    t = Telnet(timeout=8)
    txt, _ = t.read_for(2.0)
    print("--- 横幅 ---")
    print(txt.strip() or "(无输出)")
    t.send("echo __PROBE_OK__; uname -a; ifconfig 2>/dev/null | head -20")
    txt, hit = t.read_for(4.0, stop_on="__PROBE_OK__")
    print("--- 回应 ---")
    print(txt.strip() or "(无输出)")
    t.close()
    return 0


def run(cmds, timeout=60):
    t = Telnet(timeout=10)
    t.read_for(1.2)  # 吃掉横幅
    rc_all = 0
    for c in cmds:
        marker = "__LMI_END_%d__" % (int(time.time() * 1000) % 100000)
        full = f"{c} ; echo {marker} rc=$?"
        print(f"\n$ {c}")
        t.send(full)
        txt, hit = t.read_for(timeout, stop_on=marker)
        # 去掉回显的第一行
        lines = txt.splitlines()
        if lines and c[:20] in lines[0]:
            lines = lines[1:]
        body = "\n".join(l for l in lines if marker not in l and "__LMI_END" not in l)
        print(body.rstrip() or "(无输出)")
        if not hit:
            print(f"  !! 未在 {timeout}s 内看到结束标记，命令可能仍在跑或已断开")
            rc_all = 2
            break
        for l in lines:
            if "rc=" in l:
                try:
                    v = int(l.split("rc=")[-1].strip())
                    if v != 0:
                        rc_all = v
                except Exception:
                    pass
    t.close()
    return rc_all


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(64)
    mode = sys.argv[1]
    if mode == "probe":
        sys.exit(probe())
    elif mode == "run":
        args = sys.argv[2:]
        tmo = 60
        if args and args[0] == "--timeout":
            tmo = int(args[1])
            args = args[2:]
        if not args:
            print("没有命令")
            sys.exit(64)
        sys.exit(run(args, tmo))
    else:
        print(__doc__)
        sys.exit(64)
