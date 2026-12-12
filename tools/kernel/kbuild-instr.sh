#!/bin/bash
# 在 qcacld probe 路径插入 pr_err 探针，定位 -1 的确切来源
# 背景：cnss 报 "Failed to probe host driver, err = -1" 但 qcacld 无任何日志，
#       怀疑 osif_psoc_sync_create_and_trans 或 hdd_init_qdf_ctx 静默返回 EPERM
set -uo pipefail

SRC=/home/charleschan/kernel-src
TOP=android_kernel_xiaomi_sm8250-a5b3099017ae581aae8bf597b2f9c8c765026af1
BUILD=$SRC/$TOP
OUT=out
MK="make O=$OUT ARCH=arm64 LLVM=1 LLVM_IAS=1"
OPS=drivers/staging/qcacld-3.0/core/hdd/src/wlan_hdd_driver_ops.c

say() { echo "[instr-kbuild] $*"; }
die() { echo "[instr-kbuild][FAIL] $*"; exit 1; }

cd "$BUILD" || die "进不去 $BUILD"
TS=$(date +%Y%m%d-%H%M%S)
cp "$OPS" "/tmp/wlan_hdd_driver_ops.c.bak-$TS" || die "备份失败"
say "已备份 -> /tmp/wlan_hdd_driver_ops.c.bak-$TS"

python3 - "$OPS" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()

def patch(old, new, tag):
    global s
    if new in s:
        print(f"[patch] {tag} 已存在")
        return
    if old not in s:
        print(f"[patch] {tag} 未找到锚点")
        sys.exit(1)
    s = s.replace(old, new, 1)
    print(f"[patch] {tag} 已插入")

# 1. hdd_soc_probe 入口 + psoc sync
patch(
"""	hdd_info("probing driver");

	errno = osif_psoc_sync_create_and_trans(&psoc_sync);
	if (errno)
		return errno;""",
"""	hdd_info("probing driver");
	pr_err("LMI-INSTR: hdd_soc_probe enter\\n");

	errno = osif_psoc_sync_create_and_trans(&psoc_sync);
	pr_err("LMI-INSTR: psoc_sync_create_and_trans ret=%d\\n", errno);
	if (errno)
		return errno;""", "hdd_soc_probe-entry")

# 2. hdd_init_qdf_ctx
patch(
"""	errno = hdd_init_qdf_ctx(dev, bdev, bus_type, bid);
	if (errno)
		goto unlock;

	dp_prealloc_init();""",
"""	errno = hdd_init_qdf_ctx(dev, bdev, bus_type, bid);
	pr_err("LMI-INSTR: hdd_init_qdf_ctx ret=%d\\n", errno);
	if (errno)
		goto unlock;

	dp_prealloc_init();""", "hdd_init_qdf_ctx")

# 3. hdd_context_create
patch(
"""	hdd_ctx = hdd_context_create(dev);
	if (IS_ERR(hdd_ctx)) {
		errno = PTR_ERR(hdd_ctx);
		goto assert_fail_count;
	}

	errno = hdd_wlan_startup(hdd_ctx);""",
"""	hdd_ctx = hdd_context_create(dev);
	if (IS_ERR(hdd_ctx)) {
		errno = PTR_ERR(hdd_ctx);
		pr_err("LMI-INSTR: hdd_context_create FAILED err=%d\\n", errno);
		goto assert_fail_count;
	}
	pr_err("LMI-INSTR: hdd_context_create ok\\n");

	errno = hdd_wlan_startup(hdd_ctx);
	pr_err("LMI-INSTR: hdd_wlan_startup ret=%d\\n", errno);""", "hdd_context_create")

# 4. hdd_psoc_create_vdevs
patch(
"""	status = hdd_psoc_create_vdevs(hdd_ctx);
	if (QDF_IS_STATUS_ERROR(status)) {""",
"""	status = hdd_psoc_create_vdevs(hdd_ctx);
	pr_err("LMI-INSTR: hdd_psoc_create_vdevs status=%d\\n", status);
	if (QDF_IS_STATUS_ERROR(status)) {""", "hdd_psoc_create_vdevs")

open(p, "w").write(s)
PY
[ $? -ne 0 ] && die "打补丁失败"

say "探针数量：$(grep -c 'LMI-INSTR' "$OPS")"

NJ=$(nproc)
say "开始编译（-j$NJ，$(date +%H:%M:%S)）"
$MK -j"$NJ" KCFLAGS="-Wno-error" Image > /tmp/kbuild-instr.log 2>&1
rc=$?
if [ $rc -ne 0 ]; then
    echo "[instr-kbuild][FAIL] 编译失败"
    grep -nE "(^|: )(error|fatal error):" /tmp/kbuild-instr.log | head -20
    tail -25 /tmp/kbuild-instr.log
    exit 1
fi
say "编译完成（$(date +%H:%M:%S)）"
md5sum "$OUT/arch/arm64/boot/Image"
strings "$OUT/arch/arm64/boot/Image" | grep -m1 -E "Linux version 4\.19"
echo "[instr-kbuild] ALL_DONE"
