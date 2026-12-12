#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
push-file.py —— 通过 USB 网络把本地文件推到设备（nc 监听 + 原始 socket 发送）

用法：
  python push-file.py images/boot-safe2.img /tmp/safe2.img

关键点：nc 必须在前台跑并**保持 telnet 会话不关**，否则 telnetd 挂断时
会把后台子进程一起收掉（SIGHUP）。所以整个流程共用一个 telnet 会话。
"""
import socket, sys, os, time, hashlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lmi_telnet import Telnet

HOST, PORT = "172.16.42.1", 9000


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        sys.exit(64)
    src, dst = sys.argv[1], sys.argv[2]
    if not os.path.exists(src):
        sys.exit("找不到 %s" % src)
    size = os.path.getsize(src)
    h = hashlib.md5()
    with open(src, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    md5 = h.hexdigest()
    print("本地 %s  %d 字节  md5=%s" % (src, size, md5))

    t = Telnet(timeout=10)
    t.read_for(1.0)

    # 前台跑 nc，收到 EOF 后打印结束标记；会话保持不关
    marker = "__RCVDONE_%d__" % (int(time.time()) % 100000)
    t.send("nc -l -p %d > %s ; echo %s" % (PORT, dst, marker))
    time.sleep(0.8)

    print("连接 %s:%d ..." % (HOST, PORT))
    try:
        s = socket.create_connection((HOST, PORT), timeout=15)
    except Exception as e:
        print("!!! 连不上：%s" % e)
        print("    设备上 nc 可能没起来，输出如下：")
        print(t.read_for(3.0)[0])
        t.close()
        sys.exit(2)

    t0 = time.time()
    sent = 0
    with open(src, "rb") as f:
        while True:
            b = f.read(1 << 20)
            if not b:
                break
            s.sendall(b)
            sent += len(b)
            print("\r  已发送 %d/%d (%d%%)" % (sent, size, sent * 100 // size), end="", flush=True)
    s.shutdown(socket.SHUT_WR)
    s.close()
    dt = time.time() - t0
    print("\n  完成 %.1f MiB / %.1fs = %.1f MiB/s"
          % (sent / 1048576, dt, sent / 1048576 / max(dt, .001)))

    txt, hit = t.read_for(30.0, stop_on=marker)
    if not hit:
        print("!!! 没等到 nc 结束标记，设备侧输出：")
        print(txt[-800:])

    # 同一个会话里继续校验
    print("\n--- 设备侧校验 ---")
    m2 = "__CK_%d__" % (int(time.time()) % 100000)
    t.send("ls -l %s ; md5sum %s ; echo %s" % (dst, dst, m2))
    out, _ = t.read_for(60.0, stop_on=m2)
    print(out.strip())
    t.close()

    if md5 not in out:
        print("\n!!! md5 不一致，别往下走")
        sys.exit(2)
    print("\nmd5 一致，传输成功")


if __name__ == "__main__":
    main()
