#!/usr/bin/env python3
"""修 /.lmi-setup.sh 里的校时调用：config -v 找不到 /usr/local/bin（init 环境 PATH 不含它）。"""
SETUP = "/.lmi-setup.sh"
src = open(SETUP, encoding="utf-8").read()

OLD = '''if command -v lmi-timesync >/dev/null 2>&1; then
    lmi-timesync || echo "[s] 校时失败（不影响本地运行）"
fi'''

NEW = '''if [ -x /usr/local/bin/lmi-timesync ]; then
    /usr/local/bin/lmi-timesync || echo "[s] 校时失败（不影响本地运行）"
fi'''

if OLD in src:
    src = src.replace(OLD, NEW)
    open(SETUP, "w", encoding="utf-8").write(src)
    print("已改为绝对路径调用")
elif NEW in src:
    print("已是绝对路径，跳过")
else:
    print("!!! 未匹配，请人工检查")
