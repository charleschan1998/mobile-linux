# 大文件清单（未纳入版本库）

以下文件因体积或性质未提交到 git，此处记录 SHA256 以便校验与追溯。

## 为什么排除

| 类别 | 原因 |
|---|---|
| `Image-*` (45 MB × 6) | 内核编译产物，可由 `tools/kernel/kbuild-*.sh` 重建 |
| `boot-*.img.gz` (29 MB × 10) | boot 镜像产物，可由 `tools/image/repack-boot2.py` 重建 |
| `initramfs-*.cpio` | 中间产物 |
| `ramdisk*.bin` | 中间产物 |
| `ofox-lmi.img` (134 MB) | 第三方 recovery，官方下载 |
| `twrp-lmi.img` (8.7 MB) | 第三方 recovery，官方下载 |
| `mi_unlock.zip` (51 MB) | 小米解锁工具，官方下载 |
| `zeros64m.img` (64 MB) | 测试用零文件，`dd if=/dev/zero` 即可 |
| `zadig.exe` (5 MB) | Windows USB 驱动工具，官网下载 |

## 如何重建

```bash
# 内核
./tools/kernel/kbuild-fw.sh          # 产出 Image

# initramfs（打补丁 + 加固件）
python3 tools/image/patch-ramdisk-init.py --in ramdisk.bin --out r1.bin
python3 tools/image/cpio-add-tree.py --cpio r1.bin --srcdir firmware/fw \
        --dest lib/firmware --out ramdisk-new.bin

# boot.img
python3 tools/image/repack-boot2.py --src boot.img --kernel Image \
        --ramdisk ramdisk-new.bin --out boot-new.img
```

## 校验

```bash
cd artifacts && sha256sum -c SHA256SUMS
```

`SHA256SUMS` 由 `classify.py` 在归档时生成，路径相对于原始工作目录。
