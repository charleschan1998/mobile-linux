#!/usr/bin/env python3
"""把 /.lmi-setup.sh 里的校时调用从前面挪到末尾（dockerd 之后、rootfs setup done 之前）。
刚开机时 USB 网卡仍在重枚举，越晚执行成功率越高。幂等。"""
SETUP = "/.lmi-setup.sh"
src = open(SETUP, encoding="utf-8").read()

BLOCK = '''# 校时：设备无 RTC，开机时间会停在 1970，导致 npm/pip 报 CERT_NOT_YET_VALID
# 旧实现直接信任 ntpd 退出码，实测返回 0 却不改时间；改为年份校验 + HTTP Date 兜底
if [ -x /usr/local/bin/lmi-timesync ]; then
    /usr/local/bin/lmi-timesync || echo "[s] 校时失败（不影响本地运行）"
fi'''

MARKER = 'echo "[s] rootfs setup done"'
TAIL_MARK = "# ==== 校时（放在最后：开机初网络未就绪，早跑必失败）===="

if TAIL_MARK in src:
    print("已在末尾，跳过")
    raise SystemExit

if BLOCK in src:
    src = src.replace(BLOCK + "\n\n", "", 1)
    src = src.replace(BLOCK, "", 1)
    print("已从原位置移除")
else:
    print("原位置块未找到（可能已移动）")

if MARKER in src:
    new_tail = TAIL_MARK + "\n" + BLOCK.replace(
        "# 校时：设备无 RTC，开机时间会停在 1970，导致 npm/pip 报 CERT_NOT_YET_VALID\n# 旧实现直接信任 ntpd 退出码，实测返回 0 却不改时间；改为年份校验 + HTTP Date 兜底\n",
        ""
    ) + "\n\n" + MARKER
    src = src.replace(MARKER, new_tail, 1)
    print("已插入到末尾")
else:
    print("!!! 找不到锚点")

open(SETUP, "w", encoding="utf-8").write(src)
print("写回完成")
