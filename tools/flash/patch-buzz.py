#!/usr/bin/env python3
import re, sys

R = "/home/charleschan/.local/var/pmbootstrap/chroot_rootfs_xiaomi-lmi/usr/share/initramfs"

BUZZ = "beebzzr -b {n} -d {d} 2>/dev/null || true\necho \"[pmOS-rd] BUZZ {n}\"\n"

def patch(path, inserts):
    src = open(path, encoding="utf-8").read()
    if "BUZZ" in src:
        print("already patched:", path); return
    for anchor, n, d in inserts:
        # 在 anchor 所在行的下一行插入
        idx = src.find(anchor)
        if idx < 0:
            print(f"ANCHOR NOT FOUND: {anchor!r} in {path}")
            sys.exit(1)
        eol = src.find("\n", idx) + 1
        src = src[:eol] + BUZZ.format(n=n, d=d) + src[eol:]
    open(path, "w", encoding="utf-8").write(src)
    print("patched:", path)

patch(f"{R}/init.sh", [
    ("setup_log", 1, 800),
    ("start_unudhcpd", 2, 300),
    ("mount_subpartitions", 3, 300),
])

# init_2nd: 在 switch_root 前震 4 下
p2 = f"{R}/init_2nd.sh"
s = open(p2, encoding="utf-8").read()
if "BUZZ 4" in s:
    print("already patched:", p2)
else:
    m = re.search(r"^.*switch_root.*$", s, re.M)
    if not m:
        print("no switch_root found in init_2nd.sh"); sys.exit(1)
    ins = BUZZ.format(n=4, d=300)
    s = s[:m.start()] + ins + s[m.start():]
    open(p2, "w", encoding="utf-8").write(s)
    print("patched:", p2)

print("---- init.sh 关键片段 ----")
for i, line in enumerate(open(f"{R}/init.sh", encoding="utf-8"), 1):
    if "BUZZ" in line or "setup_log" in line or "start_unudhcpd" in line or "mount_subpartitions" in line:
        print(i, line.rstrip())
print("---- init_2nd.sh 片段 ----")
for i, line in enumerate(open(p2, encoding="utf-8"), 1):
    if "BUZZ" in line or "switch_root" in line:
        print(i, line.rstrip())
