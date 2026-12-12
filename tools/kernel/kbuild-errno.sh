#!/bin/bash
# 探针：qdf_status_from_os_return 的 default 分支会吞掉未映射 errno 并返回 E_PERM
# 目标：打印真实 errno + 调用栈，定位 hdd_context_create 里到底哪个调用失败
set -uo pipefail

SRC=/home/charleschan/kernel-src
TOP=android_kernel_xiaomi_sm8250-a5b3099017ae581aae8bf597b2f9c8c765026af1
BUILD=$SRC/$TOP
OUT=out
MK="make O=$OUT ARCH=arm64 LLVM=1 LLVM_IAS=1"
ST=drivers/staging/qca-wifi-host-cmn/qdf/linux/src/qdf_status.c
LK=drivers/staging/qca-wifi-host-cmn/qdf/linux/src/qdf_lock.c

say() { echo "[errno-kbuild] $*"; }
die() { echo "[errno-kbuild][FAIL] $*"; exit 1; }

cd "$BUILD" || die "进不去 $BUILD"
TS=$(date +%Y%m%d-%H%M%S)
cp "$ST" "/tmp/qdf_status.c.bak-$TS"; cp "$LK" "/tmp/qdf_lock.c.bak-$TS"
say "已备份 qdf_status.c / qdf_lock.c"

python3 - "$ST" "$LK" <<'PY'
import sys
st, lk = sys.argv[1], sys.argv[2]

s = open(st).read()
old = """	case -ETIMEDOUT:
		return QDF_STATUS_E_TIMEOUT;
	default:
		return QDF_STATUS_E_PERM;
	}
}"""
new = """	case -ETIMEDOUT:
		return QDF_STATUS_E_TIMEOUT;
	default:
		pr_err("LMI-INSTR: from_os_return UNMAPPED errno=%d -> E_PERM\\n", rc);
		dump_stack();
		return QDF_STATUS_E_PERM;
	}
}"""
if "LMI-INSTR: from_os_return" in s:
    print("[patch] status 已有探针")
elif old in s:
    open(st, "w").write(s.replace(old, new, 1)); print("[patch] status 探针已插入")
else:
    print("[patch] status 未找到锚点"); sys.exit(1)

s = open(lk).read()
old2 = """		QDF_ASSERT(0);
		return QDF_STATUS_E_PERM;"""
new2 = """		QDF_ASSERT(0);
		pr_err("LMI-INSTR: qdf_mutex_release pid mismatch lock_pid=%d cur=%d\\n",
		       lock->process_id, current->pid);
		dump_stack();
		return QDF_STATUS_E_PERM;"""
if "LMI-INSTR: qdf_mutex_release" in s:
    print("[patch] lock 已有探针")
elif old2 in s:
    open(lk, "w").write(s.replace(old2, new2, 1)); print("[patch] lock 探针已插入")
else:
    print("[patch] lock 未找到锚点（可忽略）")
PY

NJ=$(nproc)
say "开始编译（-j$NJ，$(date +%H:%M:%S)）"
$MK -j"$NJ" KCFLAGS="-Wno-error" Image > /tmp/kbuild-errno.log 2>&1
rc=$?
if [ $rc -ne 0 ]; then
    echo "[errno-kbuild][FAIL] 编译失败"
    grep -nE "(^|: )(error|fatal error):" /tmp/kbuild-errno.log | head -20
    tail -25 /tmp/kbuild-errno.log
    exit 1
fi
say "编译完成（$(date +%H:%M:%S)）"
md5sum "$OUT/arch/arm64/boot/Image"
strings "$OUT/arch/arm64/boot/Image" | grep -m1 -E "Linux version 4\.19"
echo "[errno-kbuild] ALL_DONE"
