#!/usr/bin/env python3
# ============================================================================
# lmi_sh.py —— 通过 telnet 在手机 Linux 上执行命令
#
#   python3 lmi_sh.py "uname -a" "cat /proc/cmdline"
#   python3 lmi_sh.py -f cmds.txt
#
# 最小 telnet 客户端：处理 IAC 协商（一律拒绝），剥掉控制字符。
# ============================================================================
import socket, sys, time, re, argparse

HOST = "172.16.42.1"
PORT = 23

IAC, DONT, DO, WONT, WILL, SB, SE = 255, 254, 253, 252, 251, 250, 240

def read_until(sock, deadline, idle=0.6):
    """读到 deadline 或连续 idle 秒没有新数据"""
    buf = bytearray()
    last = time.time()
    while time.time() < deadline:
        sock.settimeout(0.2)
        try:
            chunk = sock.recv(65536)
            if not chunk:
                break
            buf += chunk
            last = time.time()
        except socket.timeout:
            if buf and time.time() - last > idle:
                break
        except Exception:
            break
    return bytes(buf)

def strip_iac(data, sock):
    """处理 telnet 协商并剥掉 IAC 序列"""
    out = bytearray()
    i = 0
    n = len(data)
    while i < n:
        b = data[i]
        if b == IAC:
            if i + 1 >= n:
                break
            cmd = data[i+1]
            if cmd in (DO, DONT, WILL, WONT):
                if i + 2 >= n:
                    break
                opt = data[i+2]
                if cmd == DO:
                    sock.sendall(bytes([IAC, WONT, opt]))
                elif cmd == WILL:
                    sock.sendall(bytes([IAC, DONT, opt]))
                i += 3
                continue
            elif cmd == SB:
                j = data.find(bytes([IAC, SE]), i)
                i = (j + 2) if j >= 0 else n
                continue
            else:
                i += 2
                continue
        if b == 0:
            i += 1
            continue
        out.append(b)
        i += 1
    return bytes(out)

ANSI = re.compile(rb"\x1b\[[0-9;?]*[a-zA-Z]|\x1b[()][A-Z0-9]|\x1b[=>]|\r")

def run(cmds, host=HOST, port=PORT, verbose=False):
    sock = socket.create_connection((host, port), timeout=5)
    # 等 banner
    raw = read_until(sock, time.time() + 3, idle=0.5)
    banner = ANSI.sub(b"", strip_iac(raw, sock)).decode("utf-8", "replace")

    results = []
    for c in cmds:
        marker = "__LMI_%d__" % int(time.time() * 1000 % 1000000)
        payload = "%s; echo %s\n" % (c, marker)
        sock.sendall(payload.encode())
        deadline = time.time() + 30
        acc = b""
        while time.time() < deadline:
            chunk = read_until(sock, time.time() + 1.5, idle=0.4)
            if not chunk:
                if marker.encode() in acc:
                    break
                continue
            acc += strip_iac(chunk, sock)
            if marker.encode() in acc:
                break
        text = ANSI.sub(b"", acc).decode("utf-8", "replace")
        # 去掉回显的整行命令和 marker 行
        lines = [l for l in text.splitlines()
                 if marker not in l and l.strip() != c.strip() and l.strip() != ""]
        results.append((c, "\n".join(lines)))
    sock.close()
    return banner, results

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("cmds", nargs="*")
    ap.add_argument("-f", "--file")
    ap.add_argument("--host", default=HOST)
    ap.add_argument("--port", type=int, default=PORT)
    a = ap.parse_args()

    cmds = list(a.cmds)
    if a.file:
        cmds += [l.strip() for l in open(a.file, encoding="utf-8")
                 if l.strip() and not l.startswith("#")]
    if not cmds:
        cmds = ["uname -a"]

    banner, results = run(cmds, a.host, a.port)
    print("=" * 70)
    print("banner:", banner.strip()[:200])
    print("=" * 70)
    for c, out in results:
        print("\n$ " + c)
        print(out if out.strip() else "(无输出)")

if __name__ == "__main__":
    main()
