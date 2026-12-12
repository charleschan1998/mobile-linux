#!/usr/bin/env python3
import os, shutil, hashlib, subprocess, sys, re

DIR = "/home/charleschan/.local/var/pmbootstrap/cache_git/pmaports/device/downstream/linux-xiaomi-lmi"
SRC = "/home/charleschan/kx"
FLAVOR = "xiaomi-lmi"

# 1) 备份原始 APKBUILD
orig = os.path.join(DIR, "APKBUILD")
bak = os.path.join(DIR, "APKBUILD.source-build.bak")
if os.path.exists(orig) and not os.path.exists(bak):
    shutil.copy2(orig, bak)
    print("backup ->", bak)

# 2) 复制内核产物到包目录
files = []
def put(src, name):
    dst = os.path.join(DIR, name)
    shutil.copy2(src, dst)
    os.chmod(dst, 0o644)
    files.append(name)

put(os.path.join(SRC, "boot/vmlinuz"), "vmlinuz")
put(os.path.join(SRC, "usr/share/kernel", FLAVOR, "kernel.release"), "kernel.release")
dtbs = sorted(os.listdir(os.path.join(SRC, "boot/dtbs/qcom")))
for d in dtbs:
    put(os.path.join(SRC, "boot/dtbs/qcom", d), d)
print("sources:", files)

# 3) 计算 sha512
sums = []
for f in files:
    h = hashlib.sha512(open(os.path.join(DIR, f), "rb").read()).hexdigest()
    sums.append(f"{h}  {f}")

# 4) 生成预编译内核 APKBUILD
apk = f'''# Reference: <https://postmarketos.org/vendorkernel>
# 本地重建版：直接打包 D-v46 已知可用内核产物（vmlinuz + dtb），不编译源码。
# 原始源码构建配方备份在同目录 APKBUILD.source-build.bak
maintainer=""
pkgname=linux-xiaomi-lmi
pkgver=4.19.325
pkgrel=9
pkgdesc="xiaomi lmi kernel (prebuilt known-good D-v46, no compile)"
arch="aarch64"
_flavor="{FLAVOR}"
url="https://github.com/LineageOS/android_kernel_xiaomi_sm8250"
license="GPL-2.0-only"
options="!strip !check !tracedeps !archcheck !fhs"
source="vmlinuz
	kernel.release
	{" ".join(dtbs)}
"

build() {{
	:
}}

package() {{
	install -Dm644 "$srcdir"/vmlinuz "$pkgdir"/boot/vmlinuz
	install -Dm644 "$srcdir"/kernel.release \\
		"$pkgdir"/usr/share/kernel/$_flavor/kernel.release
	install -dm755 "$pkgdir"/boot/dtbs/qcom
	for dtb in {" ".join(dtbs)}; do
		install -Dm644 "$srcdir/$dtb" "$pkgdir"/boot/dtbs/qcom/$dtb
	done
}}

sha512sums="
{chr(10).join(sums)}
"
'''
open(orig, "w", encoding="utf-8").write(apk)
print("APKBUILD written, bytes:", len(apk))
print(subprocess.run(["sed", "-n", "1,20p", orig], capture_output=True, text=True).stdout)
