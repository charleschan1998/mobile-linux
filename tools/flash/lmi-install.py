#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
lmi-install.py —— 通过 USB 网络把 pmOS 根分区装进 lmi 的 userdata

为什么不再用 fastboot：lmi 的 ABL 对大文件 `flash userdata` 会中途死掉
（两次实测：1426MB 原始镜像只写到 47.6%，679MB sparse 镜像 0 字节后 USB 端点超时）。
改成：把 boot 刷成带 hook 的镜像 → 手机上跑起 Linux → 由手机自己 dd 写盘。

流程（每步不过就停，绝不继续）：
  0 等 172.16.42.1:23 可连（telnetd 由 initramfs 的 hook 起）
  1 体检：cmdline / userdata 节点 / tmpfs 空间 / 网卡
  2 宿主连手机 9000 端口推 rootfs.img.gz（276.7 MiB）
  3 手机上 md5 校验收到的文件
  4 gunzip | dd 写 userdata
  5 回读校验：losetup -Pf + blkid 必须能看到 pmos_root_uuid
  6 touch /tmp/lmi_go 放行 init，让它继续挂根分区并 switch_root
  7 观测 22 端口
"""
import hashlib, os, socket, sys, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lmi_telnet import Telnet, HOST, PORT

ROOT = os.path.dirname(os.path.abspath(__file__))
GZ = os.path.join(ROOT, "images", "xiaomi-lmi.img.gz")
RAW = os.path.join(ROOT, "images", "xiaomi-lmi.img")
ROOT_UUID = "5d7553f3-7498-4444-a92f-a06d90bcd5ad"
RECV = "/tmp/lmi_recv.bin"


def say(msg):
    print(f"{time.strftime('%H:%M:%S')}  {msg}", flush=True)


def die(msg):
    say(f"!!! 中止：{msg}")
    sys.exit(1)


class Dev:
    def __init__(self):
        self.t = None

    def connect(self, wait=180):
        say(f"等待 {HOST}:{PORT} 可连（最长 {wait}s）")
        t0 = time.time()
        last = ""
        while time.time() - t0 < wait:
            try:
                self.t = Telnet(timeout=5)
                self.t.read_for(1.0)
                say(f"连上了（{time.time()-t0:.0f}s）")
                return
            except Exception as e:
                last = str(e)
                time.sleep(2)
        die(f"{wait}s 内连不上 telnet（{last}）")

    def cmd(self, c, timeout=60, quiet=False):
        if not quiet:
            print(f"\n$ {c}", flush=True)
        marker = "__E%d__" % (int(time.time() * 1000) % 1000000)
        self.t.send(f"{c} ; echo {marker} rc=$?")
        txt, hit = self.t.read_for(timeout, stop_on=marker)
        lines = txt.splitlines()
        if lines and c[:24] in lines[0]:
            lines = lines[1:]
        body = "\n".join(l for l in lines if "__E" not in l and marker not in l)
        rc = 0
        for l in lines:
            if "rc=" in l:
                try:
                    rc = int(l.rsplit("rc=", 1)[1].strip())
                except Exception:
                    pass
        if not quiet:
            print(body.rstrip() or "(无输出)", flush=True)
        if not hit:
            die(f"命令在 {timeout}s 内没有回显结束标记，连接可能已断：{c[:60]}")
        return rc, body

    def must(self, c, timeout=60, expect=None):
        rc, body = self.cmd(c, timeout)
        if rc != 0:
            die(f"命令返回 {rc}：{c[:70]}")
        if expect and expect not in body:
            die(f"输出里没有预期的 {expect!r}：{c[:70]}")
        return body


def md5_of(path, limit=None):
    h = hashlib.md5()
    n = 0
    with open(path, "rb") as f:
        while True:
            b = f.read(1 << 22)
            if not b:
                break
            if limit and n + len(b) > limit:
                b = b[:limit - n]
            h.update(b)
            n += len(b)
            if limit and n >= limit:
                break
    return h.hexdigest()


def push(dev, path, expect_size):
    say(f"推送 {os.path.basename(path)}（{expect_size/1048576:.1f} MiB）到 {HOST}:9000")
    s = socket.create_connection((HOST, 9000), timeout=20)
    s.settimeout(60)
    sent = 0
    t0 = time.time()
    last = 0
    with open(path, "rb") as f:
        while True:
            b = f.read(1 << 20)
            if not b:
                break
            s.sendall(b)
            sent += len(b)
            if time.time() - last > 5:
                last = time.time()
                sp = sent / max(0.001, time.time() - t0) / 1048576
                print(f"    {sent/1048576:7.1f} / {expect_size/1048576:.1f} MiB "
                      f"({sent*100//expect_size}%)  {sp:.1f} MiB/s", flush=True)
    s.shutdown(socket.SHUT_WR)
    s.close()
    dt = time.time() - t0
    say(f"推送完成 {sent} 字节，用时 {dt:.1f}s（{sent/1048576/dt:.1f} MiB/s）")
    if sent != expect_size:
        die(f"发送字节数 {sent} != 文件大小 {expect_size}")


def main():
    if not os.path.exists(GZ):
        die(f"找不到 {GZ}")
    gz_size = os.path.getsize(GZ)
    say(f"本地 rootfs.gz  {gz_size} 字节")
    say("计算本地 md5 …")
    gz_md5 = md5_of(GZ)
    raw_head_md5 = md5_of(RAW, limit=1024)
    say(f"  gz  md5 = {gz_md5}")
    say(f"  raw 前 1024 字节 md5 = {raw_head_md5}")

    dev = Dev()
    dev.connect(180)

    say("===== 步骤 1：体检 =====")
    dev.must("cat /proc/cmdline")
    dev.must("ls -l /dev/disk/by-partlabel/ | head -40")
    dev.must("df -h /tmp / 2>/dev/null; free 2>/dev/null | head -3")
    dev.must("ifconfig 2>/dev/null | grep -A2 '172\\.16\\.42\\.1'")
    dev.must("losetup -a 2>/dev/null; echo ---; wc -c < " + RECV + " 2>/dev/null")

    say("===== 步骤 2：推送 rootfs =====")
    push(dev, GZ, gz_size)

    say("===== 步骤 3：手机上校验收到的大小与 md5 =====")
    size = dev.must(f"wc -c < {RECV}").strip().splitlines()[-1].strip()
    if not size.isdigit() or int(size) != gz_size:
        die(f"手机上文件大小 {size} != 本地 {gz_size}（传输被截断）")
    md5 = dev.must(f"md5sum {RECV}")
    if gz_md5 not in md5:
        die(f"手机上 md5 不匹配：{md5.strip()}")
    say("  ✓ 大小与 md5 完全一致，可以写盘")

    say("===== 步骤 4：写 userdata =====")
    dev.must("umount -l /sysroot 2>/dev/null; losetup -D 2>/dev/null; echo clean")
    dev.cmd(f"gunzip -c {RECV} | dd of=/dev/disk/by-partlabel/userdata bs=4M 2>&1 | tail -5",
            timeout=1800)
    dev.must("sync; echo synced")

    say("===== 步骤 5：回读校验 =====")
    head = dev.must("dd if=/dev/disk/by-partlabel/userdata bs=512 count=2 2>/dev/null | md5sum")
    if raw_head_md5 not in head:
        die(f"userdata 前 1024 字节 md5 不匹配，写盘结果可疑：{head.strip()}")
    say("  ✓ 前 1024 字节（GPT 头）与镜像一致")
    dev.must("losetup -D 2>/dev/null; lo=$(losetup --show -Pf /dev/disk/by-partlabel/userdata); "
             "echo loop=$lo; blkid | head -20; losetup -D")
    # 再确认一次 UUID
    out = dev.must("lo=$(losetup --show -Pf /dev/disk/by-partlabel/userdata); "
                   "blkid | grep -c " + ROOT_UUID + "; losetup -D")
    if not any(l.strip().isdigit() and int(l.strip()) >= 1
               for l in out.splitlines() if l.strip().isdigit()):
        die(f"回读时找不到 pmos_root_uuid={ROOT_UUID}，GPT/ext4 可能没写对")
    say("  ✓ blkid 能看到 pmos_root_uuid")

    say("===== 步骤 6：放行 init =====")
    dev.must("touch /tmp/lmi_go; echo released")
    say("  已放行。init 会继续 losetup → 挂根分区 → switch_root。")

    say("===== 步骤 7：观测 22 端口（最长 300s）=====")
    t0 = time.time()
    ok = False
    while time.time() - t0 < 300:
        try:
            s = socket.create_connection((HOST, 22), timeout=3)
            s.close()
            ok = True
            break
        except Exception:
            time.sleep(3)
    if ok:
        say(f"  ✓ SSH 端口 22 已开放（{time.time()-t0:.0f}s）")
        say("  下一步：ssh charleschan@172.16.42.1   密码 lmi2026")
    else:
        say("  ✗ 300s 内 22 端口未开放")
        say("  设备仍在 initramfs（telnet 172.16.42.1:23 可继续排查）")
        sys.exit(3)


if __name__ == "__main__":
    main()
