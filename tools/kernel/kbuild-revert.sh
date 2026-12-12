#!/bin/bash
# 手工反向撤销所有调试插桩（/tmp 备份已被清理）
set -uo pipefail

SRC=/home/charleschan/kernel-src
TOP=android_kernel_xiaomi_sm8250-a5b3099017ae581aae8bf597b2f9c8c765026af1
BUILD=$SRC/$TOP
OUT=out
MK="make O=$OUT ARCH=arm64 LLVM=1 LLVM_IAS=1"

say() { echo "[revert] $*"; }
die() { echo "[revert][FAIL] $*"; exit 1; }
cd "$BUILD" || die "进不去 $BUILD"

python3 - <<'PY'
import os

def fix(path, pairs):
    s = open(path).read()
    for old, new, tag in pairs:
        if old in s:
            s = s.replace(old, new)
            print(f"  [ok] {os.path.basename(path)}: {tag}")
        elif new in s:
            print(f"  [skip] {os.path.basename(path)}: {tag} 已是原始状态")
        else:
            print(f"  [WARN] {os.path.basename(path)}: {tag} 未匹配")
    open(path, "w").write(s)

# 1) qdf_trace.c —— 撤销强制 ERROR 打印
fix("drivers/staging/qca-wifi-host-cmn/qdf/linux/src/qdf_trace.c", [(
"""	if ((print_ctrl_obj[idx].cat_info[category].category_verbose_mask &
	     QDF_TRACE_LEVEL_TO_MODULE_BITMASK(verbose)) ||
	    verbose <= QDF_TRACE_LEVEL_ERROR) {""",
"""	if (print_ctrl_obj[idx].cat_info[category].category_verbose_mask &
	    QDF_TRACE_LEVEL_TO_MODULE_BITMASK(verbose)) {""",
"trace 强制打印")])

# 2) qdf_status.c —— 撤销 from_os_return 探针
fix("drivers/staging/qca-wifi-host-cmn/qdf/linux/src/qdf_status.c", [(
"""	default:
		pr_err("LMI-INSTR: from_os_return UNMAPPED errno=%d -> E_PERM\\n", rc);
		dump_stack();
		return QDF_STATUS_E_PERM;""",
"""	default:
		return QDF_STATUS_E_PERM;""",
"from_os_return 探针")])

# 3) qdf_lock.c —— 撤销 mutex 探针
fix("drivers/staging/qca-wifi-host-cmn/qdf/linux/src/qdf_lock.c", [(
"""		pr_err("LMI-INSTR: qdf_mutex_release pid mismatch lock_pid=%d cur=%d\\n",
		       lock->process_id, current->pid);
		dump_stack();
		return QDF_STATUS_E_PERM;""",
"""		return QDF_STATUS_E_PERM;""",
"mutex 探针")])

# 4/5) 逐行删除 LMI-INSTR / LMI2: 探针行
for path in ("drivers/staging/qcacld-3.0/core/hdd/src/wlan_hdd_driver_ops.c",
             "drivers/staging/qcacld-3.0/core/hdd/src/wlan_hdd_main.c"):
    lines = open(path).read().split("\n")
    kept = [l for l in lines if "LMI-INSTR" not in l and "LMI2:" not in l]
    removed = len(lines) - len(kept)
    open(path, "w").write("\n".join(kept))
    print(f"  [ok] {os.path.basename(path)}: 删除 {removed} 行探针")
PY

say "残留检查："
if grep -rn "LMI-INSTR\|LMI2:" drivers/staging/qca-wifi-host-cmn/ drivers/staging/qcacld-3.0/ 2>/dev/null | head -5; then
    die "仍有残留"
else
    say "干净"
fi

NJ=$(nproc)
say "开始编译（-j$NJ，$(date +%H:%M:%S)）"
$MK -j"$NJ" KCFLAGS="-Wno-error" Image > /tmp/kbuild-clean2.log 2>&1
rc=$?
if [ $rc -ne 0 ]; then
    echo "[revert][FAIL] 编译失败"
    grep -nE "(^|: )(error|fatal error):" /tmp/kbuild-clean2.log | head -20
    tail -25 /tmp/kbuild-clean2.log
    exit 1
fi
say "编译完成（$(date +%H:%M:%S)）"
md5sum "$OUT/arch/arm64/boot/Image"
strings "$OUT/arch/arm64/boot/Image" | grep -m1 -E "Linux version 4\.19"
grep -E "FW_LOADER_USER_HELPER_FALLBACK" "$OUT/.config"
echo "[revert] ALL_DONE"
