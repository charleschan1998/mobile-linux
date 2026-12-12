#!/usr/bin/env python3
# 在 /.lmi-setup.sh 里注入 cgroup v1 挂载（docker/runc 必需）
p = '/.lmi-setup.sh'
s = open(p, encoding='utf-8').read()

MARK = '[s] cgroup v1'
BLOCK = '''# cgroup v1 挂载（docker/runc 必需；initramfs 的 init 不做这件事）
if ! grep -qs 'cgroup_root' /proc/mounts; then
    mkdir -p /sys/fs/cgroup
    mount -t tmpfs -o mode=755 cgroup_root /sys/fs/cgroup 2>/dev/null
    for _s in cpuset cpu cpuacct blkio memory devices freezer pids net_cls net_prio perf_event; do
        mkdir -p "/sys/fs/cgroup/$_s"
        mount -t cgroup -o "$_s" cgroup "/sys/fs/cgroup/$_s" 2>/dev/null
    done
    echo "[s] cgroup v1 已挂载: $(ls /sys/fs/cgroup | tr '\\n' ' ')"
fi
# 容器互通需要转发
if [ -w /proc/sys/net/ipv4/ip_forward ]; then echo 1 > /proc/sys/net/ipv4/ip_forward; fi

echo "[s] rootfs setup done"'''

if MARK in s:
    print('已经包含 cgroup 挂载，跳过')
else:
    if 'echo "[s] rootfs setup done"' not in s:
        print('!! 找不到锚点，未修改')
        raise SystemExit(1)
    s = s.replace('echo "[s] rootfs setup done"', BLOCK, 1)
    open(p, 'w', encoding='utf-8').write(s)
    print('已注入 cgroup 挂载')
