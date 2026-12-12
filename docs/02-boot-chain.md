# 启动链：分区、boot.img、initramfs

> 理解这一层，才能理解为什么「改 rootfs 的配置文件无效」、
> 为什么「固件要放进 initramfs」、为什么「`reboot` 不工作」。
> 本项目 80% 的困惑都源于对这一层的误解。

---

## 1. 分区布局

设备采用 **A/B 双分区**（Android 10+ 标准）：

```
mmcblk0
├── p1   gpt / 保护分区
├── p2   xbl_a / xbl_b            引导加载程序
├── p3   ...
├── boot_a      ← 内核 + initramfs（我们刷这里）
├── boot_b      ← 备份槽
├── dtbo_a / dtbo_b               设备树覆盖
├── vbmeta_a / vbmeta_b           AVB 校验元数据
├── super                         动态分区容器（system/vendor/product）
├── userdata
└── ...
```

**查看实际布局**：

```bash
ls -l /dev/block/by-name/
# boot_a -> ../../mmcblk0pXX
# boot_b -> ../../mmcblk0pYY
```

**当前使用哪个槽**：

```bash
cat /proc/cmdline | tr ' ' '\n' | grep -i slot
# androidboot.slot_suffix=_a   表示用 A 槽
```

> **注意**：刷机时如果只刷 `boot_a` 而设备从 `boot_b` 启动，
> 你的改动不会生效，而且**看不出任何错误**。
> 刷之前先确认当前槽。

---

## 2. boot.img 格式

```
偏移            内容
─────────────────────────────────────────────
0x0000          boot header（"ANDROID!" magic）
                ├─ 0x08  kernel_size
                ├─ 0x10  ramdisk_size
                ├─ 0x18  second_size
                ├─ 0x24  page_size          ← 关键，从这读，不要硬编码
                └─ 0x670 dtb_size
page            kernel
page + align(k) ramdisk          ← 必须按 page 对齐
+ align(r)      second
+ align(s)      dtb
+ align(d)      vbmeta（896 字节）
+ ...           AVB footer（64 字节，在分区最末尾）
─────────────────────────────────────────────
分区总大小       128 MiB（134217728 字节），零填充
```

### 2.1 偏移计算（容易错的地方）

```python
pg = struct.unpack_from("<I", d, 36)[0]     # page_size
ks = struct.unpack_from("<I", d, 8)[0]      # kernel_size
rs = struct.unpack_from("<I", d, 16)[0]     # ramdisk_size
ss = struct.unpack_from("<I", d, 24)[0]     # second_size
ds = struct.unpack_from("<I", d, 0x670)[0]  # dtb_size

off_k = pg
off_r = off_k + align(ks, pg)               # ← 这里
off_s = off_r + align(rs, pg)
off_d = off_s + align(ss, pg)
end   = off_d + align(ds, pg)
```

**如果漏了 `align()`**，ramdisk 起点会错几个字节。
本项目实际踩到的是**差 16 字节** —— header 能解析（因为它只读 size 字段），
但解压出来是垃圾，内核拿不到 init，表现为「刷完不启动」。

这类 bug 极其隐蔽：`fastboot flash` 成功、header 校验通过、
但设备就是不动。

### 2.2 校验工具

```bash
python3 tools/image/check-bootimg.py boot.img
```

会检查：

- magic 是否是 `ANDROID!`
- page_size 是否合理（2048 / 4096 / 8192）
- 各段 size 与 offset 是否自洽
- 段是否超出分区边界

---

## 3. AVB（Android Verified Boot）

### 3.1 结构

```
vbmeta 分区
  └─ vbmeta header
       └─ hashtree descriptor（描述 boot 分区的 hash）

boot 分区末尾
  ├─ vbmeta 结构（896 字节，含 boot 的 hash）
  └─ AVB footer（64 字节，含 vbmeta 偏移和 magic）
```

启动时 bootloader 会：

1. 读 boot 分区末尾的 AVB footer
2. 用 footer 里的偏移找到 vbmeta
3. 校验 vbmeta 的签名
4. 用 vbmeta 里的 hash 校验 boot 内容

**任何一项不符 → 拒绝启动**（或者显示警告后启动，取决于设备解锁状态）。

### 3.2 我们的处理

本项目设备已解锁 bootloader，所以：

- **可以**刷入未签名的 boot.img（bootloader 会显示警告但继续）
- **但是** AVB footer 如果完全缺失/损坏，某些 bootloader 版本会直接拒绝

所以 `repack-boot2.py` 的做法是：

1. 重新计算 kernel/ramdisk 段的布局
2. 在 dtb 之后写入 **896 字节 vbmeta**（重新计算 boot 的 hash）
3. 在分区末尾写入 **64 字节 AVB footer**
4. 零填充到 128 MiB

这样 bootloader 的 AVB 检查能「形式上通过」（hash 对得上），
不需要额外的 `fastboot --disable-verification`。

### 3.3 如果不想处理 AVB

```bash
fastboot --disable-verification flash vbmeta vbmeta.img
fastboot flash boot boot.img
```

刷一个空的 vbmeta（禁用校验）。代价是每次开机有警告画面
（但本设备屏幕坏了，看不见，无所谓）。

> 本项目选择**保留 AVB 结构**，因为：
> 1. 不用额外刷 vbmeta，步骤更少
> 2. 万一以后要恢复原厂，分区状态更干净

---

## 4. initramfs 内部：`init` 做了什么

这是**最关键**的一节。

### 4.1 真实流程（2026-12-12 实测证据）

```
内核解压 initramfs 到 rootfs (tmpfs)
    ↓
执行 /init（PID 1 = "/bin/busybox ash /init"）
    ↓
/init:
  1. mount /proc, /sys, /dev
  2. 挂载真实 rootfs（ext4 /dev/sda34）到 /newroot
  3. 写 /tmp/udhcpd.conf 并启动 udhcpd（← 事故根源，见 05-networking）
  4. chroot /newroot                 ← 注意：chroot，不是 switch_root
  5. 在 chroot 里启动 dropbear
  6. 在 chroot 里执行 /.lmi-setup.sh
  7. 脚本结束，PID 1 进入等待（**从未 exec 任何 init 程序**）
```

**实测证据**（在设备上执行）：

```bash
$ sudo tr '\0' ' ' < /proc/1/cmdline; echo
/bin/busybox ash /init            ← PID 1 是 ash 脚本，不是 busybox init applet
$ cat /proc/1/comm
init                              ← busybox 在 pid=1 时把 comm 改成 "init"，容易误判
$ sudo readlink /proc/1/exe
/usr/bin/busybox

$ sudo awk '$5=="/"{print}' /proc/1/mountinfo
1 1 0:2 / / rw - rootfs none rw,size=3695132k,...      ← / 仍是 initramfs！
$ sudo cat /proc/1/mountinfo | grep sda34
26 1 259:18 / /newroot rw,relatime - ext4 /dev/sda34   ← rootfs 在 /newroot
```

**关键陷阱**：`ssh` 登录后执行 `findmnt /` 会显示 `ext4 /dev/sda34`，
因为你的 shell 已经 `chroot` 到 `/newroot` 里了。
**但 PID 1 的 `/` 从来没有变过，仍是 initramfs。**
判断依据必须是 `/proc/1/mountinfo`，不是 `findmnt /`。

### 4.2 三个致命后果

#### 后果 1：内核的根永远是 tmpfs

`chroot` 只改变**进程**看到的根，**内核的根从来没变**。

```
进程视角（chroot 后）:  /lib/firmware/...  → 真实 rootfs 上的文件
内核视角（request_firmware）: /lib/firmware/... → initramfs (tmpfs) 上的文件
```

**所以：固件必须打进 initramfs。**
放在 rootfs 的 `/lib/firmware` 里，内核永远看不见。

验证：

```bash
# 你的 shell 看到的（chroot 后）
ls /lib/firmware/qca6390/

# PID 1 看到的（= 内核根）
sudo ls /proc/1/root/lib/firmware/qca6390/

# 如果第二个命令找不到，内核也找不到
```

#### 后果 2：openrc 从未 boot，`/etc/local.d` 不执行

`/init` 是一个 **ash 脚本**（PID 1 = `busybox ash /init`），
它做完挂载、chroot、起 dropbear、跑 `/.lmi-setup.sh` 之后就进入等待，
**从未 exec 任何 init 程序**。

容易误判的地方：系统里**确实有** `/etc/inittab`，里面也**确实写了** openrc：

```bash
$ sudo head -6 /etc/inittab
::sysinit:/sbin/openrc sysinit
::sysinit:/sbin/openrc boot
::wait:/sbin/openrc default
```

但这张表是给 **busybox init applet** 读的，而 PID 1 是 **ash 脚本**，不是 init applet。
**`/etc/inittab` 从头到尾没有被读取过。**

证据：

```bash
$ sudo rc-service local status
 * You are attempting to run an openrc service on a
 * system which openrc did not boot.
 * You may be inside a chroot or you may have used
 * another initialization system to boot this system.
```

```bash
$ sudo rc-status
Runlevel: default
 swapfile                    [ stopped ]
 dbus                        [ stopped ]
 lmi-qrtr-ns                 [ stopped ]
 wpa_supplicant              [ stopped ]
 dropbear                    [ stopped ]
 local                       [ stopped ]      ← 全 stopped
 ...
```

`/etc/runlevels/default/` 里的符号链接**是存在的**（`local`、`dropbear`、`lmi-wlan-on`…），
但没有任何东西去遍历它们。

所以：

- `rc-update`、`rc-service`、`rc-status` 全部无效（`rc-service` 会警告）
- `/etc/local.d/*.start` 永远不会执行
- `/etc/init.d/*` 里的脚本不会自动跑
- **唯一可靠的自启入口是 `/.lmi-setup.sh`**

验证：

```bash
sudo tr '\0' ' ' < /proc/1/cmdline; echo
# 期望：/bin/busybox ash /init     ← 是脚本，不是 init applet

sudo rc-service local status 2>&1 | head -2
# 期望：出现 "openrc did not boot" 警告
```

#### 后果 3：`reboot` 不工作

`reboot(2)` 系统调用在非标准 init 环境下会被拦（CAP_SYS_BOOT 检查、
`/run/systemd` 不存在等），但**错误被吞掉**，`sudo reboot` 返回 0。

**唯一可靠的重启方式**：

```bash
sudo sh -c 'sync; echo b > /proc/sysrq-trigger'
```

`b` = immediate reboot，由内核直接执行，绕过所有用户态。
**必须先 `sync`**，否则文件系统可能损坏。

---

## 5. `switch_root` vs `chroot`（必须搞清楚）

| | `chroot` | `switch_root` |
|---|---|---|
| 改变进程的根 | ✅ | ✅ |
| 改变内核的根 | ❌ | ✅ |
| 卸载旧 root | ❌ | ✅ |
| 能否 `exec` 新 init | 可以但不彻底 | 标准做法 |
| 本项目是否使用 | ✅ **是** | ❌ **从未使用** |

`switch_root` 的语义是「把根切过去，然后 exec 新的 init，
旧的 initramfs 被完全丢弃」。这是正常 Linux 启动的做法。

本项目**没有做这一步**，因为：

1. initramfs 的 `init` 是手写的（不是 busybox 的标准脚本）
2. 它的设计目标是「挂载 rootfs 然后 chroot 进去跑东西」，
   而不是「交接给一个完整的 init 系统」
3. 结果是：**initramfs 一直活着，成为系统的一部分**

这个设计选择带来了一系列后果（见 §4.2），
但也带来一个好处：**initramfs 里的工具在系统运行时一直可用**
（比如 `busybox`、`udhcpc`）。

---

## 6. 修改 initramfs 的正确方式

### 6.1 不要解压-修改-重打包

```bash
# ❌ 不推荐
mkdir tmp && cd tmp
zcat ../ramdisk.bin | cpio -idm
# 修改...
find . | cpio -o -H newc | gzip > ../new.bin
```

问题：

- 改变条目顺序
- 改变 inode / 时间戳
- 可能丢失硬链接
- 可能改变权限
- 无法保证「只有你想改的那个文件变了」

对于有 316 个条目、包含固件和关键脚本的 initramfs，
任何一个意外变化都可能导致启动失败，而且**极难定位**。

### 6.2 正确做法：只替换目标条目

```bash
python3 tools/image/patch-ramdisk-init.py --in ramdisk.bin --out ramdisk-new.bin
```

脚本做的事：

1. 二进制解析 cpio（不依赖 `cpio` 命令）
2. 定位目标条目
3. 替换内容，重新计算该条目长度
4. **其余条目逐字节复制**
5. 自检：条目数、每个条目的 name/size/mode 对比

输出示例：

```
条目数 = 316
替换条目: init (3842 -> 3762 字节)
其余 315 个条目：逐字节校验通过
```

### 6.3 添加文件（固件）

```bash
python3 tools/image/cpio-add-tree.py \
    --cpio ramdisk.bin \
    --srcdir firmware/fw \
    --dest lib/firmware \
    --out ramdisk-new.bin
```

支持子目录（会递归添加），同样带逐字节自检。

---

## 7. 完整刷机流程

```bash
# 1. 确认当前槽
adb shell getprop ro.boot.slot_suffix    # 或者从 /proc/cmdline 看
# 假设是 _a

# 2. 进 fastboot
adb reboot bootloader
# 或者：关机后按住音量下 + 电源

# 3. 确认设备
fastboot devices

# 4. 备份当前 boot（重要！）
fastboot fetch boot /tmp/boot-backup.img
# 如果不支持 fetch，用 dd：
# adb shell su -c 'dd if=/dev/block/by-name/boot_a of=/sdcard/boot-backup.img'

# 5. 刷入
fastboot flash boot new-boot.img

# 6. 重启
fastboot reboot

# 7. 验证（等 15 秒）
ssh charleschan@192.168.31.188 'cat /proc/sys/kernel/random/boot_id'
# 对比重启前的 boot_id，确认真的重启了
```

### 7.1 刷坏了怎么办

**症状**：设备不启动，WiFi 不出现，SSH 连不上。

**恢复步骤**：

1. **进 fastboot**：关机，按住音量下 + 电源 10 秒
2. **刷回备份**：

```bash
fastboot flash boot boot-backup.img
fastboot reboot
```

3. **如果 fastboot 也进不去**：进 EDL 模式（`9008`），用 `edl` 工具恢复
   （需要授权文件，风险较高）

**这就是为什么要备份 boot 分区。** 没有备份，一次刷坏就要走 EDL。

---

## 8. 关键路径速查

| 东西 | 在哪一层 | 路径 |
|---|---|---|
| 内核 | boot.img | kernel 段 |
| initramfs | boot.img | ramdisk 段（gzip cpio） |
| `init` 脚本 | initramfs | `/init` |
| 固件（内核要读） | **initramfs** | `/lib/firmware/...` |
| 固件（人要看） | rootfs | `/lib/firmware/...`（副本） |
| 自启脚本 | rootfs | `/.lmi-setup.sh` |
| 设备端工具 | rootfs | `/usr/local/bin/lmi-*` |
| WiFi 密码 | rootfs | `/etc/lmi-wifi.secret`（600） |
| 内核配置 | — | `/proc/config.gz`（如果开了 IKCONFIG） |

---

## 9. 一句话记住

> **这台设备没有 `switch_root`。**
> 所以：内核看不见 rootfs 的文件，init 系统不存在，`reboot` 不工作。
> 所有「改配置没生效」的困惑，先回到这句话。
