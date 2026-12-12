#!/bin/bash
# 在 hdd_context_create 内逐步插桩，定位 err=-1 的确切阶段
set -uo pipefail

SRC=/home/charleschan/kernel-src
TOP=android_kernel_xiaomi_sm8250-a5b3099017ae581aae8bf597b2f9c8c765026af1
BUILD=$SRC/$TOP
OUT=out
MK="make O=$OUT ARCH=arm64 LLVM=1 LLVM_IAS=1"
MAIN=drivers/staging/qcacld-3.0/core/hdd/src/wlan_hdd_main.c

say() { echo "[ctx-kbuild] $*"; }
die() { echo "[ctx-kbuild][FAIL] $*"; exit 1; }

cd "$BUILD" || die "进不去 $BUILD"
TS=$(date +%Y%m%d-%H%M%S)
cp "$MAIN" "/tmp/wlan_hdd_main.c.bak-$TS" || die "备份失败"
say "已备份 -> /tmp/wlan_hdd_main.c.bak-$TS"

python3 - "$MAIN" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()

def patch(old, new, tag):
    global s
    if new in s:
        print(f"[patch] {tag} 已存在"); return
    cnt = s.count(old)
    if cnt != 1:
        print(f"[patch] {tag} 锚点出现 {cnt} 次，跳过"); return
    s = s.replace(old, new, 1)
    print(f"[patch] {tag} 已插入")

patch("""	hdd_ctx = hdd_cfg80211_wiphy_alloc();
	if (!hdd_ctx) {""",
"""	hdd_ctx = hdd_cfg80211_wiphy_alloc();
	pr_err("LMI2: wiphy_alloc %s\\n", hdd_ctx ? "ok" : "FAIL");
	if (!hdd_ctx) {""", "wiphy_alloc")

patch("""	hdd_ctx->parent_dev = dev;
	hdd_ctx->last_scan_reject_vdev_id = WLAN_UMAC_VDEV_ID_MAX;""",
"""	pr_err("LMI2: delayed_work ok\\n");
	hdd_ctx->parent_dev = dev;
	hdd_ctx->last_scan_reject_vdev_id = WLAN_UMAC_VDEV_ID_MAX;""", "delayed_work")

patch("""	ret = hdd_objmgr_create_and_store_psoc(hdd_ctx, DEFAULT_PSOC_ID);""",
"""	pr_err("LMI2: cfg_parse ok\\n");
	ret = hdd_objmgr_create_and_store_psoc(hdd_ctx, DEFAULT_PSOC_ID);""", "cfg_parse")

patch("""	hdd_cfg_params_init(hdd_ctx);""",
"""	pr_err("LMI2: objmgr ok\\n");
	hdd_cfg_params_init(hdd_ctx);""", "objmgr")

patch("""	ret = hdd_context_init(hdd_ctx);

	if (ret)
		goto err_hdd_objmgr_destroy;""",
"""	ret = hdd_context_init(hdd_ctx);
	pr_err("LMI2: hdd_context_init ret=%d\\n", ret);

	if (ret)
		goto err_hdd_objmgr_destroy;""", "hdd_context_init")

patch("""	hdd_set_wlan_logging(hdd_ctx);""",
"""	pr_err("LMI2: netlink ok\\n");
	hdd_set_wlan_logging(hdd_ctx);""", "netlink")

open(p, "w").write(s)
print("[patch] 探针总数:", s.count("LMI2:"))
PY

NJ=$(nproc)
say "开始编译（-j$NJ，$(date +%H:%M:%S)）"
$MK -j"$NJ" KCFLAGS="-Wno-error" Image > /tmp/kbuild-ctx.log 2>&1
rc=$?
if [ $rc -ne 0 ]; then
    echo "[ctx-kbuild][FAIL] 编译失败"
    grep -nE "(^|: )(error|fatal error):" /tmp/kbuild-ctx.log | head -20
    tail -25 /tmp/kbuild-ctx.log
    exit 1
fi
say "编译完成（$(date +%H:%M:%S)）"
md5sum "$OUT/arch/arm64/boot/Image"
strings "$OUT/arch/arm64/boot/Image" | grep -m1 -E "Linux version 4\.19"
echo "[ctx-kbuild] ALL_DONE"
