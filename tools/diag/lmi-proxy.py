#!/usr/bin/env python3
"""极简 HTTP/HTTPS 代理，只为让 USB 直连的 lmi 设备能通过 Windows 主机出网。

监听 172.16.42.2:3128（USB 网段本机地址），支持：
  - CONNECT 隧道（HTTPS / 任意 TCP over 代理）
  - 普通 HTTP 绝对 URI 转发
不依赖任何第三方库，不需要管理员权限。

用法：
  python lmi-proxy.py            # 默认 172.16.42.2:3128
  python lmi-proxy.py 3128       # 指定端口
"""
import socket
import sys
import threading
import time

BIND_IP = "172.16.42.2"
PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 3128
BUFSIZE = 65536
CONNECT_TIMEOUT = 12
IDLE_TIMEOUT = 300

_log_lock = threading.Lock()


def log(msg):
    with _log_lock:
        print(f"[{time.strftime('%H:%M:%S')}] {msg}", flush=True)


def pipe(src, dst, tag):
    """单向搬运，直到一端 EOF 或出错。"""
    try:
        while True:
            data = src.recv(BUFSIZE)
            if not data:
                break
            dst.sendall(data)
    except (OSError, socket.timeout):
        pass
    finally:
        for s in (src, dst):
            try:
                s.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass


def relay(a, b, tag):
    t = threading.Thread(target=pipe, args=(a, b, tag + ">"), daemon=True)
    t.start()
    pipe(b, a, tag + "<")
    t.join(timeout=5)


def read_headers(sock):
    """读到 \\r\\n\\r\\n 为止，返回 (头部文本, 已多读的剩余字节)。"""
    buf = b""
    while b"\r\n\r\n" not in buf:
        chunk = sock.recv(BUFSIZE)
        if not chunk:
            return None, b""
        buf += chunk
        if len(buf) > 65536:
            return None, b""
    head, _, rest = buf.partition(b"\r\n\r\n")
    return head.decode("latin-1"), rest


def handle(client, addr):
    client.settimeout(CONNECT_TIMEOUT)
    try:
        head, rest = read_headers(client)
        if not head:
            return
        lines = head.split("\r\n")
        parts = lines[0].split()
        if len(parts) < 3:
            return
        method, target, ver = parts[0], parts[1], parts[2]

        if method.upper() == "CONNECT":
            host, _, port = target.rpartition(":")
            port = int(port or 443)
            upstream = socket.create_connection((host, port), timeout=CONNECT_TIMEOUT)
            client.sendall(b"HTTP/1.1 200 Connection Established\r\n\r\n")
            log(f"CONNECT {host}:{port} <- {addr[0]}")
            client.settimeout(IDLE_TIMEOUT)
            upstream.settimeout(IDLE_TIMEOUT)
            relay(client, upstream, f"{host}:{port}")
            return

        # 普通 HTTP：target 应是绝对 URI
        if not target.lower().startswith("http://"):
            client.sendall(b"HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n")
            return
        rest_of_url = target[len("http://"):]
        hostport, _, path = rest_of_url.partition("/")
        path = "/" + path
        host, _, port = hostport.partition(":")
        port = int(port or 80)

        upstream = socket.create_connection((host, port), timeout=CONNECT_TIMEOUT)
        upstream.settimeout(IDLE_TIMEOUT)
        client.settimeout(IDLE_TIMEOUT)

        # 重写请求行 + 补 Host，其余头原样转发
        new_lines = [f"{method} {path} {ver}"]
        has_host = False
        for ln in lines[1:]:
            low = ln.lower()
            if low.startswith("proxy-connection:"):
                continue
            if low.startswith("host:"):
                has_host = True
            new_lines.append(ln)
        if not has_host:
            new_lines.append(f"Host: {hostport}")
        new_lines.append("Connection: close")
        req = ("\r\n".join(new_lines) + "\r\n\r\n").encode("latin-1")
        upstream.sendall(req)
        if rest:
            upstream.sendall(rest)

        log(f"GET  {host}:{port}{path} <- {addr[0]}")
        relay(client, upstream, f"{host}{path}")
    except Exception as e:
        try:
            client.sendall(b"HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\n\r\n")
        except OSError:
            pass
        log(f"ERR  {addr[0]}: {type(e).__name__} {e}")
    finally:
        try:
            client.close()
        except OSError:
            pass


def main():
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind((BIND_IP, PORT))
    srv.listen(128)
    log(f"代理已启动 {BIND_IP}:{PORT}  (CONNECT + HTTP)")
    while True:
        try:
            c, a = srv.accept()
        except OSError:
            continue
        threading.Thread(target=handle, args=(c, a), daemon=True).start()


if __name__ == "__main__":
    main()
