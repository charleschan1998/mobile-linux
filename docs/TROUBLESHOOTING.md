# 排障手册 — 按「现象」索引

> 这份文档记录本项目中**真实发生过**的每一个故障。
> 每条都包含：现象 → 根因 → 解法 → 如何确认。
> 按「你看到什么」查，不要按「你觉得是哪一层」查。

## 目录

- [A. 内核与固件](#a-内核与固件)
- [B. 启动与系统](#b-启动与系统)
- [C. 网络与 DHCP](#c-网络与-dhcp)
- [D. WiFi](#d-wifi)
- [E. 工具与环境](#e-工具与环境)
- [F. 电源与电池](#f-电源与电池)
- [G. 时间与路由](#g-时间与路由)
- [H. Docker 与构建环境](#h-docker-与构建环境)

---

# A. 内核与固件

## A1. 内核起来就黑屏 / DSI Oops，串口最后一行是 `request_firmware`

**现象**

```
msm_dsi_ctrl_probe: ...
Unable to handle kernel NULL pointer dereference
```

或者干脆卡在 `request_firmware: waiting for ...` 之后不再前进。

**根因**

内核配置里 `CONFIG_FW_LOADER_USER_HELPER_FALLBACK=y`。

`request_firmware()` 在直接读文件系统失败后，会**回落到用户态 helper**：
在 `/sys/class/firmware/<name>/` 下创建 `loading` / `data` 节点，
然后**阻塞等待**用户态程序（通常是 udev）把 `loading` 写成 `0`。

但我们的 initramfs 里**没有 udev**，没有任何东西会去写那个 `loading`。
于是内核死等 60 秒超时，屏幕驱动的 probe 在超时后拿到错误指针继续执行 → Oops。

**解法**

```bash
# 内核 .config
# CONFIG_FW_LOADER_USER_HELPER_FALLBACK is not set
```

用 `tools/kernel/kbuild-fw.sh` 重新编译（该脚本会强制关掉这个选项并校验）。

**确认**

```bash
# 设备上
zcat /proc/config.gz | grep FW_LOADER
# 期望：
# CONFIG_FW_LOADER=y
# CONFIG_FW_LOADER_USER_HELPER=y      <- 可以留
# # CONFIG_FW_LOADER_USER_HELPER_FALLBACK is not set   <- 必须
```

> `USER_HELPER` 可以留，`USER_HELPER_FALLBACK` 必须关。
> 前者只在显式调用 `request_firmware_nowait` 且指定 `uevent=true` 时用；
> 后者是「找不到就偷偷回落到用户态」，正是致命的那个。

---

## A2. 固件明明放在 rootfs 的 `/lib/firmware`，内核却说找不到

**现象**

`cfg_parse` 失败、`WCNSS_qcom_cfg.ini` 读不到、`probe` 返回 `-1`。
但 `ssh` 进去 `ls /lib/firmware/wlan/qca_cld/` 文件明明在。

**根因（本项目最反直觉的一点）**

**这台设备从来没有执行过 `switch_root`。**

initramfs 的 `init` 是这么工作的：

```
内核 → 解压 initramfs 到 rootfs(tmpfs) → 执行 /init
     → /init 里 mount 真实 rootfs 到 /mnt
     → chroot /mnt  (注意：是 chroot，不是 switch_root)
     → 在 chroot 里启动 dropbear / 业务脚本
```

后果：

- **PID 1 的根仍然是 initramfs（tmpfs）**，内核视角的 `/` 从未改变。
- 我们 `chroot` 进去看到的 `/lib/firmware`，是 chroot 之后的视图。
- 而 `request_firmware()` 运行在**内核上下文**，它解析路径时用的是
  **内核的 root（= initramfs）**，不是任何进程的 chroot。

所以：**rootfs 里的固件，内核永远看不见。**

**解法**

把固件**打进 initramfs**：

```bash
python3 tools/image/cpio-add-tree.py \
    --cpio ramdisk.bin \
    --srcdir firmware/fw \
    --dest lib/firmware \
    --out ramdisk-new.bin
```

需要打进 initramfs 的至少包括：

```
lib/firmware/wlan/qca_cld/WCNSS_qcom_cfg.ini
lib/firmware/wlan/qca_cld/wlan_mac.bin
lib/firmware/wlan/qca_cld/*.bin
lib/firmware/qca6390/amss20.bin
lib/firmware/qca6390/bdwlan.e*
lib/firmware/qca6390/m3.bin
lib/firmware/qca6390/Data.msc
```

> `qca6390` 目录名是**对的**，不要改成 `qca6391`。
> QCA6391 复用 QCA6390 的固件包，驱动里写死的路径就是 `qca6390`。

**确认**

```bash
# 在 initramfs 内部视角验证（不要 chroot，直接看 PID 1 的根）
sudo ls /lib/firmware/wlan/qca_cld/
# 如果这里没有，就是没打进去 —— chroot 之后看到的不算
```

---

## A3. 重打包的 boot.img 刷进去不启动，或启动后 panic

**现象**

`fastboot flash boot` 成功，重启后无反应 / 反复重启。

**根因**

boot.img 的布局是：

```
[ 0x0000 ] boot header (page 0)
[ page   ] kernel
[ page+n ] ramdisk      <- 偏移必须按页对齐！
[ ...    ] second / dtb
```

重打包时如果直接 `len(header) + len(kernel)` 算 ramdisk 偏移，
会因为 kernel 长度不是页大小（4096）整数倍而**差几个字节**。
本项目实际踩到的是**差 16 字节** —— 头部能解析，但 ramdisk 起点错位，
解压出来是垃圾，内核拿不到 init。

**解法**

```python
pg = struct.unpack_from("<I", d, 36)[0]      # page size 从 header 读，不要硬编码
off_k = pg                                    # 内核从第 1 页开始
off_r = off_k + align(ks, pg)                 # 关键：按 page 对齐
off_s = off_r + align(rs, pg)
off_d = off_s + align(ss, pg)
```

`tools/image/repack-boot2.py` 已实现，并且会**逐字节校验**重打包结果：

```bash
python3 tools/image/repack-boot2.py \
    --src boot.img --kernel Image --ramdisk ramdisk.bin --out new.img
# 输出里应有 verify OK
```

**确认**

```bash
python3 tools/image/check-bootimg.py new.img
# 检查 header 里的 kernel_size / ramdisk_size / 各自 offset 是否自洽
```

---

## A4. `echo ON > /dev/wlan` 卡住不返回 / 卡在 `fs_ready`

**现象**

- 写 `/dev/wlan` 后命令挂住几分钟
- 或者 dmesg 里出现 `Ignore FW ready timeout for calibration mode`
- `/sys/kernel/debug/cnss/` 下 `fs_ready` 一直是 1

**根因**

`fs_ready` **不是**正常开机路径，它是**工厂冷启动校准（COLD_BOOT_CAL_START）入口**。
走这条路，驱动会进入校准模式，并且**故意忽略 FW_READY 超时**
（因为校准本来就很慢）。看起来就是「永远等不到 ready」。

正常路径只有一条：

```
echo ON > /dev/wlan
  → hdd_driver_load()
  → pld_register_driver()
  → cnss_wlan_register_driver()
  → 固件加载 → FW_READY → qcacld probe → wlan0 出现
```

**解法**

不要碰 `fs_ready`。只写 `/dev/wlan`：

```bash
echo ON > /dev/wlan
```

`device/lmi-wifi-on` 就是这么做的。

**确认**

```bash
dmesg | grep -iE 'fw_ready|cold_boot|calibration'
# 正常：应该看到 FW_READY 相关日志
# 异常：出现 calibration mode 说明误走了 fs_ready
```

---

## A5. 固件永远不发 `FW_READY`，`/dev/wlan` 写入后无进展

**现象**

dmesg 里 host cap 显示 `num_clients: 2`，然后固件侧一直等，没有任何 FW_READY。
`/dev/wlan` 写入返回了，但 wlan0 不出现。

**根因**

设备树里带了 `cnss-daemon-support` 属性。驱动据此认为
**会有 cnss-daemon 这个用户态 QMI 客户端参与**，于是把 host cap 里的
`num_clients` 设成 **2**（驱动自己 + daemon）。

固件按 `num_clients=2` 初始化，**等第二个客户端上线才开始握手**。
但我们的系统里根本没跑 cnss-daemon（它是 Android 的专有 daemon），
于是双方永远对不上，`FW_READY` 永远不会发。

驱动侧的 quirks 位：

```
0x101 = 0x100 (ENABLE_DAEMON_SUPPORT) | 0x001 (LINK_DOWN_SELF_RECOVERY)
         ^^^^^^^^^^^^^^^^^^^^^^^^^^^ 就是它导致 num_clients=2
```

**解法**

在写 `/dev/wlan` **之前**，把 `ENABLE_DAEMON_SUPPORT` 位清掉：

```bash
mount -t debugfs none /sys/kernel/debug   # 若未挂载
echo "quirks 0x1" > /sys/kernel/debug/cnss/control_params
```

`0x1` 保留了 `LINK_DOWN_SELF_RECOVERY`（链路断开自恢复，很有用），
只去掉 daemon 支持。

**顺序极其重要**：必须先改 quirks，再写 `ON`。反了就白改。

**确认**

```bash
grep -m1 '^quirks: 0x' /sys/kernel/debug/cnss/control_params
# 期望 quirks: 0x1

dmesg | grep -i 'num_clients'
# 期望 num_clients: 1
```

---

## A6. WiFi probe 失败，`err = -1`，日志里看不出任何原因

**现象**

```
wlan: probe of 0000:01:00.0 failed with error -1
```

只有 `-1`，没有别的信息。查遍代码也没有返回 `-1` 的地方。

**根因**

`qdf_status_to_os_return()` 这个函数的 `default:` 分支：

```c
default:
    return -EINVAL;  // 实际实现里，未列出的状态被映射成一个通用错误
```

更准确地说：`cfg_parse` 读不到 ini 文件时返回 `QDF_STATUS_E_FAILURE`，
而这个 status 在 `qdf_status_to_os_return()` 的 switch 里**没有对应 case**，
掉进 `default:`，返回一个 `-1`（EPERM 风格的值）。

于是「文件找不到」这个明确的原因，被伪装成了「权限不足」这种误导性错误。

**真实原因**

`fwpath` 为空，`WLAN_INI_FILE` 是**相对路径** `wlan/qca_cld/WCNSS_qcom_cfg.ini`，
拼接后变成 `/wlan/qca_cld/WCNSS_qcom_cfg.ini`（注意开头只有一个 `/`，
因为它直接拼在空的 fwpath 后面），这个路径不存在 → `cfg_parse` 失败。

**解法**

两个都要做：

1. 设置 fwpath（`lmi-wifi-on` 里做）：
   ```bash
   echo /lib/firmware > /sys/module/wlan/parameters/fwpath
   ```
2. **把 ini 真的放进 initramfs**（见 A2）。光设 fwpath 不够，
   因为 fwpath 指向的是内核根，rootfs 的 `/lib/firmware` 内核看不见。

**教训**

看到 `-1` 不要相信它是 EPERM。这个内核里 `-1` 是「某个未映射的错误」，
去查 `qdf_status_to_os_return` 的 switch 有没有漏 case。

---

## A7. dmesg 里全是 `Invalid index - -1`，没有任何 `hdd_err` 输出

**现象**

驱动明显出错了，但 dmesg 里搜不到 `hdd_err` / `wlan_hdd_*` 的任何日志，
只有一堆：

```
qdf: Invalid index - -1
```

**根因**

`qdf_trace()` 在 Android 上依赖一个由用户态（`qca-wifi-host-cnl`）初始化的
trace 上下文，其中 `qdf_pidx`（per-thread index）由 `qdf_trace_init` 分配。

在没有 Android 用户态的环境里，`qdf_pidx = -1`，
`qdf_trace` 取数组时下标越界 → 日志被直接丢弃，只打印一行 `Invalid index - -1`。

**结果**：**整个驱动的错误日志等于不存在**，只能靠返回值调试。

**解法（诊断用，非最终方案）**

临时把 `qdf_trace` 改成直接 `printk`：

```bash
./tools/kernel/kbuild-trace.sh    # 打补丁：qdf_pidx 无效时回落到 printk
```

这是**插桩内核**，只用于定位，定位完必须用 `kbuild-clean.sh` 回到干净版。

**确认**

```bash
dmesg | grep -c 'Invalid index'
# 插桩后应该大幅减少，能看到真实的 hdd_err
```

---

## A8. 每次开机 MAC 地址都不一样，路由器 IP 绑定失效

**现象**

`ip link show wlan0` 每次重启 MAC 都变（`02:00:00:xx:xx:xx` 之类），
路由器上做的 `MAC → IP` 静态绑定因此完全无效，SSH 连不上。

**根因**

`hdd_initialize_mac_address()` 有四级取 MAC 的来源，全失败时调用
`qdf_get_random_bytes()` 生成随机 MAC。

四级来源在非 Android 环境下都拿不到：

1. `nv_mac_addr`（来自 QMI / NV 分区）—— 没有 QMI 客户端
2. platform driver 提供的 MAC —— 未配置
3. `wlan_mac.bin` 文件 —— **文件不存在**
4. 随机 —— 兜底

**解法**

提供 `wlan_mac.bin`：

```
Intf0MacAddress=00EBDA66D684
END
```

放在 **initramfs 的** `/lib/firmware/wlan/qca_cld/wlan_mac.bin`
（同时也在 rootfs 放一份，方便查看）。

注意格式：
- 12 位十六进制，**无冒号**
- 必须有 `END` 结尾行
- 文件权限 644

**确认**

```bash
dmesg | grep -i 'mac address'
# 期望：using MAC address from wlan_mac.bin
ip link show wlan0 | grep ether
# 期望：00:eb:da:66:d6:84
```

---

## A9. `dev_boot` / `powerup` 写下去就阻塞，后台任务全卡死

**现象**

往某些 cnss 节点写 `powerup` 或 `dev_boot` 后，那条命令不返回，
如果是脚本里同步执行的，整个开机流程停在那里。

**根因**

这些是**同步事件**节点，写入后要等固件侧回应才返回。
如果此时 quirks 没清（A5）或固件没就绪，就是无限等待。

**解法**

- 不要用 `dev_boot` / `powerup` 手动触发，走 `echo ON > /dev/wlan`。
- 如果一定要试，**整机重启**比在坏状态里反复试更省时间
  （因为这个阻塞是不可中断的）。

---

# B. 启动与系统

## B1. `sudo reboot` 返回 0，但设备不重启

**现象**

```bash
$ sudo reboot
$ echo $?
0
# 然后……什么也没发生，SSH 还连着
```

**根因**

`reboot` 最终调用 `reboot(2)` 系统调用，在容器/chroot 环境下会被
各种检查拦下（CAP_SYS_BOOT、PID 1 不是 init、`/run/systemd` 不存在等），
但**错误被吞掉**，返回码仍是 0。

本设备的 PID 1 是 initramfs 的 `init`，不是 systemd/openrc，
`reboot` 命令走的路径根本不生效。

**解法**

```bash
sudo sh -c 'sync; echo b > /proc/sysrq-trigger'
```

`b` = immediate reboot，绕过所有用户态，由内核直接执行。
**必须先 `sync`**，否则文件系统可能损坏。

其他 sysrq 键：

| 键 | 作用 |
|---|---|
| `b` | 立即重启 |
| `o` | 立即关机 |
| `s` | 紧急 sync |
| `u` | 重新挂载为只读 |

> 如果 `echo b` 也没反应，检查 `/proc/sys/kernel/sysrq` 是否为 0（禁用了全部）。
> 写入 `1` 可临时开启。

---

## B2. `/etc/local.d/*.start` 写了但从来不会执行

**现象**

按 Alpine/OpenRC 的习惯，把开机脚本放 `/etc/local.d/foo.start`，
`chmod +x`，`rc-update add local default`，重启后**完全没执行**，
日志里一行都没有。

**根因**

**openrc 从来没有 boot 过这个系统。**

这台设备的 PID 1 是 **`/bin/busybox ash /init`** —— 一个 ash 脚本，
不是 `init` applet。它做完挂载和 chroot 之后，
**直接启动 dropbear 和业务脚本**，从来没有 `exec /sbin/init`。

容易误判的地方：`/etc/inittab` **存在**，而且里面**确实写了** openrc：

```bash
$ sudo head -3 /etc/inittab
::sysinit:/sbin/openrc sysinit
::sysinit:/sbin/openrc boot
::wait:/sbin/openrc default
```

但这张表只有 **busybox init applet** 会读。PID 1 是 ash 脚本，**这张表从未被读取**。

证据：

```bash
$ sudo rc-service local status
 * You are attempting to run an openrc service on a
 * system which openrc did not boot.

$ sudo rc-status
Runlevel: default
 swapfile        [ stopped ]
 dbus            [ stopped ]
 lmi-qrtr-ns     [ stopped ]
 wpa_supplicant  [ stopped ]
 dropbear        [ stopped ]
 local           [ stopped ]     ← 全 stopped
```

而 `/etc/runlevels/default/` 里的符号链接**是存在的** —— 只是没东西去遍历它们。

所以：

- `rc-update` 加的 runlevel 链接没有任何东西去读
- `/etc/local.d/*.start` 是 openrc 的 `local` 服务的功能，服务没跑就没这回事
- `rc-service` 查所有服务都是 `stopped`

**解法**

唯一可靠的自启入口是 **`/.lmi-setup.sh`**（由 initramfs 的 `init` 在 chroot 后调用）。

```bash
# 把逻辑写进 /.lmi-setup.sh，或者在里面 source 别的脚本
sudo vi /.lmi-setup.sh
```

`device/lmi-setup.sh` 就是完整版本，包含：SSH key 注入、WiFi 拉起、
看门狗启动、CPU 档位、电池保护。

**确认**

```bash
# 脚本里加日志，重启后看
sudo tail -30 /var/log/lmi-setup.log

# 确认 openrc 状态（应该全是 stopped，这是正常的，不是故障）
rc-status 2>/dev/null | head
```

---

## B3. 开机后 SSH 连不上，但设备其实起来了

**排查顺序**（按命中率排序）

```bash
# 1. 接口在不在
ip link | grep -E 'wlan0|usb0'

# 2. 有没有 IP
ip -4 addr show

# 3. 有没有默认路由
ip route

# 4. SSH 服务在不在
ps w | grep -E 'dropbear|sshd'
netstat -tlnp 2>/dev/null | grep -E ':22|:2222'

# 5. 防火墙（本项目没装，但确认一下）
iptables -L -n 2>/dev/null | head
```

常见原因：

| 现象 | 原因 | 解法 |
|---|---|---|
| 有 wlan0 无 IP | DHCP 没跑 / 关联失败 | `lmi-wifi-connect` |
| 有 IP 无默认路由 | DHCP 没下发 router | 手动 `ip route add default via <gw>` |
| 有 IP 但 ping 不通网关 | 关联到错的 AP / 信号太差 | `iw dev wlan0 link` 看信号 |
| 网络通但 22 端口拒绝 | dropbear 没起 | 见 B4 |

---

## B4. dropbear 没起来 / 起来了但拒绝密钥

```bash
# 手动前台启动，看真实报错
sudo /usr/sbin/dropbear -F -E -p 22
```

常见：

- **host key 不存在** → `dropbearkey -t ed25519 -f /etc/dropbear/dropbear_ed25519_host_key`
- **`/root/.ssh` 权限太宽** → `chmod 700 /root/.ssh; chmod 600 /root/.ssh/authorized_keys`
- **authorized_keys 里有 CRLF** → 从 Windows 复制过来的公钥会带 `\r`，必须 `dos2unix`
- **`/etc/dropbear` 不存在** → `mkdir -p /etc/dropbear`

---

# C. 网络与 DHCP

## C1. ★ 最严重事故：SSH 能连，但**电脑上不了网**

**现象**

- 手机（服务器）SSH 正常
- 但**电脑**的网页打不开、游戏掉线、DNS 解析失败
- 电脑 `ip route` 里默认路由变成了 `172.16.42.1`（手机的 USB 网段）
- 用户投诉：「你在做什么，导致我游戏的网络一直断啊」

**根因（两层，必须都修）**

**第一层：initramfs 的 `init` 主动写 DHCP 配置**

`initramfs/init` 第 76–92 行，会生成 `/tmp/udhcpd.conf`，其中包含：

```
opt router 172.16.42.1
opt dns   172.16.42.1
```

然后启动 `udhcpd` 在 `usb0` 上跑 DHCP 服务器。
Windows 的 USB 网卡一旦从它拿到租约，**默认路由和 DNS 就被改成 172.16.42.1**，
电脑的所有流量都往手机走 —— 而手机没有 NAT/转发，于是全网断。

**第二层：这个配置改不掉，因为它不在 rootfs 里**

`/etc/local.d/lmi-usbnet.start` 里写「清理 DHCP 配置」的逻辑**从未执行**（见 B2），
而真正写配置的代码在 **initramfs 的 `/init`** 里 —— 那是 tmpfs，
每次开机从 boot.img 解压出来，改 rootfs 里的任何文件都没用。

**解法**

直接**二进制补丁 initramfs 里的 `init`**：

```bash
python3 tools/image/patch-ramdisk-init.py \
    --in ramdisk.bin --out ramdisk-new.bin
```

这个脚本：
- 以**二进制方式**打开 cpio
- 只替换名为 `init` 的那一个条目
- 删掉含 `opt router` / `opt dns` 的行
- 其余 **315 个条目逐字节保持不变**（脚本会自检并打印校验结果）

改完重新打包 boot.img 刷入。

**验证（关键，别跳过）**

```bash
# 1. initramfs 里确认已无 router/dns
python3 - <<'EOF'
import re
d = open('ramdisk-patched.cpio','rb').read()
print('opt router 出现次数:', d.count(b'opt router'))
print('opt dns    出现次数:', d.count(b'opt dns'))
EOF
# 期望：都是 0

# 2. 设备上确认 usb0 不再发 DHCP
ssh ... 'ps w | grep udhcpd'   # 期望：没有 udhcpd 在 usb0 上

# 3. PC 上确认默认路由干净
ipconfig | findstr /i "默认网关"
# 期望：只有 192.168.31.1，没有 172.16.42.1
```

**事后加固**

即使修好了，也保留看门狗式防护：

```bash
# 删除 openrc 里残留的 unudhcpd.usb0 链接（虽然 openrc 不跑，但避免误导）
sudo rm -f /etc/runlevels/*/unudhcpd.usb0
```

> **教训**：在这台设备上，「改 rootfs 配置文件」这个动作有一半是无效的，
> 因为真正执行的是 initramfs 里的那份。判断标准：这个逻辑在
> `switch_root` 之前还是之后跑？而这里**根本没有 switch_root**。

---

## C2. `pkill -f "udhcpd -f"` 把自己杀掉了

**现象**

脚本执行到 `pkill -f "udhcpd -f"` 这行后，**脚本自己退出了**，
后面的逻辑一行都没跑。

**根因**

`pkill -f` 匹配的是**完整命令行**。而执行这条命令的 shell 进程，
其命令行里**包含** `pkill -f udhcpd -f` 这个字符串本身 —— 于是匹配到自己，
把自己 SIGTERM 了。

这是 `pkill -f` 的经典自杀陷阱。

**解法**

```bash
# 错：可能匹配到自己
pkill -f "udhcpd -f"

# 对：按进程名精确匹配（不含 -f，不匹配命令行）
pkill -x udhcpd

# 或者：拿到 PID 再精确杀
for p in $(pgrep -x udhcpd); do
    [ "$p" != "$$" ] && kill "$p"
done
```

---

## C3. WiFi 明明没连上，脚本却认为「已连接」，死循环

**现象**

看门狗日志反复出现：

```
FAIL -> reconnect -> already connected -> FAIL -> ...
```

间隔固定，永远不恢复。

**根因**

`lmi-wifi-connect` 早期的判断逻辑是「`wlan0` 有 IP 就算连上了」。
但断开 WiFi 后，**旧的 IP 仍然挂在接口上**（内核不会因为链路断就删地址）。
于是：

1. 看门狗发现没关联 → 调 `lmi-wifi-connect`
2. `lmi-wifi-connect` 看到有 IP → 直接返回「already connected」
3. 看门狗下一轮巡检 → 仍然没关联 → 回到 1

**解法**

判断条件必须是 **「已关联 AND 有 IP」**，并且重连前先清残留地址：

```bash
# 用 iw 判断真实关联状态（wpa_cli 的 socket 不可靠，见 D1）
if iw dev wlan0 link 2>/dev/null | grep -q '^Connected to'; then
    # 已关联
else
    ip addr flush dev wlan0    # 清掉残留 IP，避免误判
    # 重新关联
fi
```

`device/lmi-wifi-connect` 已按此实现。

**确认**

```bash
iw dev wlan0 link | head -3
# 已连接：Connected to xx:xx:xx...
# 未连接：Not connected.
```

---

## C4. `usb0` 上残留 `172.16.42.1/24` 和一条 linkdown 默认路由

**现象**

```bash
$ ip route
default via 192.168.31.1 dev wlan0
default via 172.16.42.1 dev usb0 linkdown    <- 这条
172.16.42.0/24 dev usb0
```

**影响**

**基本无害**。因为 `linkdown` 的路由不会被选中（内核会跳过 down 的接口），
且 metric 相同时 wlan0 那条在前。但会让排查时困惑。

**解法（可选）**

```bash
sudo ip route del default via 172.16.42.1 dev usb0 2>/dev/null
sudo ip addr flush dev usb0
```

或者在 `/.lmi-setup.sh` 里加清理。本项目选择**保留**，
因为 USB 网络作为备用通道有用（万一 WiFi 挂了还能插线救）。

---

# D. WiFi

## D1. `wpa_cli` 说连上了，`iw` 说没连上

**现象**

`wpa_cli status` 返回 `wpa_state=COMPLETED`，但 `ping` 网关不通，
`iw dev wlan0 link` 显示 `Not connected.`

**根因**

`wpa_cli` 依赖 `ctrl_interface` 的 UNIX socket。在非标准环境下：

- `wpa_supplicant` 的 socket 路径可能和 `wpa_cli` 找的不一致
- socket 文件权限/归属不对
- 更常见：**`wpa_supplicant` 状态机和驱动状态不同步**，
  supplicant 认为完成了 4 次握手，但驱动侧关联已断

**解法**

**用 `iw` 判断真实关联状态，不要用 `wpa_cli`。**

```bash
iw dev wlan0 link
```

`iw` 直接读 nl80211，反映的是**驱动/固件的真实状态**。

`device/lmi-wifi-connect` 和 `lmi-wifi-watchdog` 全部改用 `iw` 判断。

**确认关联质量**

```bash
iw dev wlan0 link
# Connected to 3c:cd:5d:xx:xx:xx (on wlan0)
#         SSID: ChanHome_5G
#         freq: 5240
#         signal: -55 dBm
#         tx bitrate: 1200.0 MBit/s
```

---

## D2. 重复执行 WiFi 初始化，把已建立的连接打断

**现象**

脚本被调用两次（比如手动跑一次 + 开机自启一次），
第二次执行后 WiFi 反而断了。

**根因**

重复写 `/dev/wlan` 会**再次触发 `hdd_driver_load()` → probe**，
驱动被重新初始化，已有的关联被销毁。

**解法**

幂等保护，开头就判断：

```bash
if [ -e /sys/class/net/wlan0 ]; then
    echo "wlan0 already exists, skip init (idempotent)"
    ip link set wlan0 up 2>/dev/null
    exit 0
fi
```

`device/lmi-wifi-on` 已实现。

---

## D3. `lmi-wifi-boot` 和 `lmi-wifi-watchdog` 抢着启动 wpa_supplicant

**现象**

开机后有两个 `wpa_supplicant` 进程，或者日志里出现
`ctrl_iface exists but is not a socket` / `Failed to initialize control interface`。

**根因**

`lmi-wifi-boot` 在开机时启动，`lmi-wifi-watchdog` 如果同时巡检到
「没连上」，也会去启一个。两个实例抢同一个 `ctrl_interface` 目录。

**解法**

1. 看门狗**延迟 90 秒**启动，等 `wifi-boot` 先跑完
2. 启动前检查是否已有实例：

```bash
if ! pgrep -x wpa_supplicant >/dev/null 2>&1; then
    wpa_supplicant -B -i wlan0 -D nl80211 -c "$CONF"
fi
```

---

## D4. WiFi 密码怎么存才安全

**做法**

```bash
# /etc/lmi-wifi.secret  权限 600，属主 root
# 第 1 行：SSID
# 第 2 行：PSK
sudo sh -c 'umask 077; printf "ChanHome_5G\n你的密码\n" > /etc/lmi-wifi.secret'
```

`lmi-wifi-boot` 读取方式：

```bash
SSID=$(sed -n 1p /etc/lmi-wifi.secret)
PSK=$(sed -n 2p  /etc/lmi-wifi.secret)
```

**不要**把密码写进 `wpa_supplicant.conf` 明文后提交到 git。
本仓库的 `.gitignore` 已排除 `*.secret` 和 `lmi-wifi.secret`。

---

# E. 工具与环境

## E1. `scp` / `sftp` 传文件失败

**现象**

```
subsystem request failed on channel 0
scp: Connection closed
```

**根因**

dropbear 编译时没带 sftp-server，且系统里也没有 `/usr/lib/ssh/sftp-server`。

**解法**

用 `cat` 管道：

```bash
cat local_file | ssh user@host 'cat > /tmp/remote_file'
```

**但注意**：base64 编码后通过命令行传输，**参数过长会断连**。
所以不要用 `ssh host "echo <超长base64> | base64 -d > file"`。

正确姿势（先传后解码，分两步）：

```bash
cat local_file | ssh host 'cat > /tmp/x && sh -n /tmp/x && sudo install -m 755 /tmp/x /usr/local/bin/x'
```

`sh -n` 先做语法检查，避免传上去一个坏脚本覆盖好的。

---

## E2. `echo 940000 > scaling_max_freq` 报 `Permission denied`

**现象**

```bash
$ echo 940000 > /sys/devices/system/cpu/cpu4/cpufreq/scaling_max_freq
sh: can't create ...: Permission denied
```

即使用 `sudo` 也一样。

**根因**

`sudo echo ... > file` 这个写法里，**重定向是由当前 shell 执行的，不是 sudo**。
当前 shell 没有 root 权限，所以打不开文件。

**解法**

```bash
# 对：把整个重定向交给 root shell
sudo sh -c 'echo 940000 > /sys/.../scaling_max_freq'

# 或者用 tee
echo 940000 | sudo tee /sys/.../scaling_max_freq
```

---

## E3. 登录后 `lmi-xxx` 命令找不到

**现象**

```bash
$ lmi-wifi-on
ash: lmi-wifi-on: not found
$ ls -l /usr/local/bin/lmi-wifi-on
-rwxr-xr-x 1 root root 2953 ... /usr/local/bin/lmi-wifi-on
```

**根因**

登录 shell 的 `PATH` 只有 `/usr/bin:/bin`，**不含 `/usr/local/bin`**。
（这个 PATH 是 initramfs 的 `init` 设的，不是登录脚本设的。）

**解法**

- 脚本内部**一律用绝对路径**调用（`/.lmi-setup.sh` 已经这么做）
- 手动操作时用绝对路径，或先 `export PATH=$PATH:/usr/local/bin`

```bash
# 想永久生效（每次登录自动加）
sudo sh -c 'grep -q usr/local/bin /etc/profile || echo "export PATH=\$PATH:/usr/local/bin" >> /etc/profile'
```

> **坑**：`/.lmi-setup.sh` 里如果写了 `lmi-cpu-mode eco` 这种相对调用，
> 会**静默失败**（找不到命令，但脚本继续跑，没有任何报错）。
> 本项目已全部改成绝对路径。这类 bug 极难发现，因为日志里什么都不显示。

---

## E4. Windows 侧 `fastboot` 认不到设备

**排查**

```powershell
# 1. 设备在不在
usbipd list          # 如果用 WSL + usbipd
Get-PnpDevice -Class USB | Where-Object {$_.Status -ne 'OK'}

# 2. 驱动对不对（应该是 Google ADB Interface / Android Bootloader Interface）
# 用 zadig 装 WinUSB，或用小米官方驱动

# 3. 设备管理器里看有没有黄色感叹号
```

**常见**

- **需要管理员权限**：`fastboot` 在普通权限下可能拿不到 USB 句柄
- **USB 3.0 口不兼容**：换 USB 2.0 口
- **线材问题**：只充电的线没有数据线芯
- **设备在 EDL 模式**（`9008`）而不是 fastboot：需要 `edl` 工具，不是 `fastboot`

---

## E5. WSL 里 `usbipd` 转发后设备时有时无

**做法**

```powershell
# 管理员 PowerShell
usbipd list
usbipd bind --busid <BUSID>
usbipd attach --wsl --busid <BUSID>
```

**坑**

- `bind` 是持久的，`attach` 是本次会话的。WSL 重启后要重新 `attach`。
- 设备重新枚举（拔插/重启）后 busid 会变，要重新 `list`。
- 如果 `attach` 后 WSL 里 `lsusb` 看不到，检查 WSL 内核是否带 `usbip` 模块。

---

# F. 电源与电池

## F1. `current_now` 的正负号搞反了

**事实**

```
current_now > 0  ->  放电（电池在输出）
current_now < 0  ->  充电（电流灌进电池）
```

单位是 **µA**（微安），不是 mA。

```bash
# 计算功率（电池侧）
V=$(cat /sys/class/power_supply/battery/voltage_now)   # µV
I=$(cat /sys/class/power_supply/battery/current_now)   # µA
awk -v v="$V" -v i="$I" 'BEGIN{printf "%.2f W\n", v*i/1e12}'
```

**判据**：`status` 字段是 `Charging` / `Discharging` / `Full` / `Not charging`。

---

## F2. 判断「插的是充电器还是电脑」

```bash
cat /sys/class/power_supply/usb/online      # 1 = USB 有电
cat /sys/class/power_supply/pc_port/online  # 1 = 对端是电脑(有数据)
```

| usb/online | pc_port/online | 结论 |
|---|---|---|
| 1 | 1 | 接电脑（可传数据） |
| 1 | 0 | 纯充电器 |
| 0 | 0 | 没插 |

---

## F3. 功耗从 1.98 W 降到 0.76 W 是怎么做到的

**根因**：内核默认 `governor=performance`，**8 个核全部锁在最高频**，
空载也在烧电。其中 `cpu7`（prime 核，最高 2.84 GHz）即使在 `schedutil` 下
也会顶到 max，必须**显式**设 `scaling_max_freq`。

**解法**：`device/lmi-cpu-mode`

```bash
lmi-cpu-mode eco        # schedutil + 大核 940 MHz  -> 0.76 W
lmi-cpu-mode balanced   # schedutil + 大核 1804 MHz -> 1.16 W
lmi-cpu-mode perf       # performance 全速          -> 1.98 W
lmi-cpu-mode status     # 查看当前
```

**实测对比**

| 档位 | 功耗 | cpu-1-3 温度 |
|---|---|---|
| perf（默认） | 1.98 W | 56 °C |
| balanced | 1.16 W | — |
| **eco** | **0.76 W** | **43 °C** |

**注意**

- 写 `scaling_max_freq` 必须 `sudo sh -c '...'`（见 E2）
- `cpu7` 是 prime 核，单独处理
- 切档后 `governor` 和 `max_freq` 都要验证，不能只看一个

---

## F4. 长期插电会不会把电池充坏？——实测结论：会，但「限充」更糟

**这个问题我一开始想错了，实测数据推翻了直觉。完整记录如下。**

### 4.1 直觉方案：限充到 40–80%

锂离子电池长期维持 100% 高电压会加速正极氧化和电解液分解。
常规做法是把电量钳在 40–80%（索尼/华硕笔记本的"电池保养"就是这个）。

**但在这台设备上，这个方案会让电池死得更快。**

### 4.2 实测：停充后设备不会转由充电器供电

```bash
# 80% 时置 charging_enabled=0
$ echo 0 > /sys/class/power_supply/battery/battery_charging_enabled

# 5 秒后观察
$ cat /sys/class/power_supply/battery/status
Charging                    ← 状态字段没更新（驱动不刷新，别被误导）
$ cat /sys/class/power_supply/battery/current_now
117675                      ← 正数 = 放电！116 mA
$ cat /sys/class/power_supply/battery/voltage_now
4163319                     ← 电压从 4.31V 掉到 4.16V
```

**关键**：插着充电器，但电池在以 **116 mA 放电**。
设备**没有**进入 supplement 模式（由 VBUS 直接供电）。

### 4.3 代价计算

| 项 | 数值 |
|---|---|
| 电池容量 | 4700 mAh |
| 80% → 40% 需要放出 | 4700 × 40% = **1880 mAh** |
| 放电电流 | 116 mA |
| 放电耗时 | 1880 ÷ 116 ≈ **16 小时** |
| 充电耗时（~1 A） | ≈ **2 小时** |
| 单周期 | **18 小时** |
| 每天循环次数 | **1.3 次** |
| 每年循环次数 | **≈ 480 次** |

锂电池典型寿命是 **500 次循环后容量降到 80%**。
也就是说：**这个策略会让电池一年就衰减 20%**。

而「一直满电」在 30 °C 环境下的年衰减约 **10–15%**。

**结论：40–80% 窗口在这台机器上比满电更伤电池。**

### 4.4 为什么不能做得更好

想实现「充到 60% 就停，且设备由充电器供电」，需要能降低充电截止电压：

```bash
$ for f in voltage_max constant_charge_current recharge_soc step_vfloat_index; do
    printf '%-24s %-10s %s\n' "$f" "$(cat /sys/class/power_supply/battery/$f)" \
        "$(stat -c %A /sys/class/power_supply/battery/$f)"
done
voltage_max              4480000    -r--r--r--     ← 只读
constant_charge_current  6000000    -r--r--r--     ← 只读
recharge_soc             99         -r--r--r--     ← 只读
step_vfloat_index        0          -r--r--r--     ← 只读
```

**全部只读。** 硬件层没有暴露「充电截止电压」的写接口。

唯一可写的是总开关 `battery_charging_enabled`，而它一关，设备就吃电池。

### 4.5 最终策略：只做温度保护

```bash
lmi-charge-guard status
```

```
模式         : temp
容量         : 80%
状态         : Charging
温度         : 292 (29.2 C)
充电开关     : 1
电流         : -1016601 uA (正=放电 负=充电)
温度阈值     : 420 停 / 380 恢复 (0.1C)
守护进程     : running (pid 7494)
```

策略：

- **平时**：正常充电到 100%，不干预（避免高频循环）
- **电池温度 ≥ 42 °C**：停充（高温 + 满电是最坏的组合）
- **降到 ≤ 38 °C**：恢复充电（4 °C 滞回，避免反复开关）
- **任何读取异常**：恢复充电（fail-safe 方向选「充」）

本机实测温度 29–32 °C，**正常情况下永不触发**，纯粹作为保险。

### 4.6 窗口模式（保留但默认关闭）

```bash
lmi-charge-guard mode window    # 切到 40-80% 窗口
lmi-charge-guard mode temp      # 切回温度模式（默认）
```

写入 `/etc/lmi-charge-guard.conf`，重启守护后生效。
脚本里明确警告了「本机会造成一天 1.3 次充放循环」。

**什么时候该用 window 模式**：
- 设备要**短期存放**（几个月不用）—— 存放在 50% 比 100% 好
- 换了支持 supplement 供电的硬件（那时窗口模式才是最优解）

### 4.7 长期插电的正确做法

| 措施 | 说明 |
|---|---|
| ✅ 保持插电 | 电池充当 UPS，断电不断服，这是无屏服务器的核心优势 |
| ✅ 保持通风 | 温度每降 10 °C，老化速率约减半 |
| ✅ 定期检查 | 每 6 个月看一次 `health` 和 `capacity` |
| ❌ 不要限充到 40–80% | 实测会引入高频循环，反而更伤 |
| ❌ 不要拆掉电池直供 | 失去 UPS，且部分机型无电池会降频/无法启动 |

检查命令：

```bash
cat /sys/class/power_supply/battery/health     # Good / Fair / Poor
cat /sys/class/power_supply/battery/capacity   # 充满时的实际值
cat /sys/class/power_supply/battery/cycle_count
```

**更换成本**：K30 Pro 电池约 50 元，更换简单。
对一台"服务器"来说，**可靠性 > 电池寿命**，这个取舍是值得的。

---

## F5. 设备突然掉电关机，SSH 全断

**排查**

```bash
# 上次是不是异常断电
dmesg | grep -iE 'power|battery|shutdown|thermal'

# 电池健康
cat /sys/class/power_supply/battery/health      # 期望 Good
cat /sys/class/power_supply/battery/capacity
cat /sys/class/power_supply/battery/temp        # 0.1°C

# 温度保护触发了吗
dmesg | grep -i thermal
```

**常见**

- 充电器功率不够（WiFi + CPU 峰值超过供电）→ 用 5V/2A 以上
- 线材接触不良 → 换线
- 电池老化 → `health` 变 `Fair`/`Poor`
- 误触 `sysrq` 的 `o`（关机）键

---

# G. 时间与路由

完整分析见 [`07-time-and-route.md`](07-time-and-route.md)，这里只给判据和解法。

## G1. 每次开机时间都是 1970-01-04

**现象**

```bash
$ date
1970-01-04 11:45:33 CST
```

**根因**

PM8150 RTC **没有备电**。驱动正常注册，但硬件不保存时间：

```
dmesg: setting system clock to 1970-01-04 03:48:29 UTC
```

`sudo hwclock -w` 会返回 0、不报错，但**写不进去**，重启后照样 1970。
不要被返回码骗了。

**解法**

联网校时。`device/lmi-timesync-boot` 等 WiFi 起来后调 `lmi-timesync`
（HTTP Date 头优先，明文不受时钟影响）：

```bash
sudo cat /var/log/lmi-timesync-boot.log
# [+5s]  === 开机校时开始，当前 1970-01-04 ...
# [+24s] HTTP 校时成功: Sat Dec 12 15:35:37 UTC 2026
```

**不要用 `ntpd` 判据**。56 年偏移远超 panic 阈值，`ntpd -q` 会**放弃校时
但返回 0**：

```bash
$ sudo ntpd -q -p 223.5.5.5; echo $?
0                    # 看起来成功
$ date +%Y
1970                 # 实际没动
```

判据必须是检查年份：`[ "$(date +%Y)" -ge 2025 ]`。

## G2. WiFi 已关联、有 IP、ping 网关通，但上不了网

**这是最容易被误判成「WiFi 没连上」的坑。**

**判据**

```bash
$ ip -br addr show wlan0
wlan0  UP  192.168.31.188/24          # 有 IP
$ iw dev wlan0 link | head -1
Connected to 8c:de:f9:d5:9e:41        # 已关联
$ sudo ping -c2 192.168.31.1
0% packet loss                        # 网关通！
$ sudo ping -c2 223.5.5.5
100% packet loss                      # 公网不通
```

**关键一步（跳过就查不出来）**

```bash
$ ip route get 223.5.5.5
223.5.5.5 via 172.16.42.2 dev usb0 src 172.16.42.1     # ← 走错口了
```

**根因**

```bash
$ ip route | grep ^default
default via 172.16.42.2 dev usb0 linkdown      # metric 0（默认值）
default via 192.168.31.1 dev wlan0 metric 310
```

拔掉 USB 后 `usb0` 接口仍存在（RNDIS gadget），只是 `DOWN`。
`ip route replace default ... dev usb0` **不会因为接口 down 就拒绝**，
照样加进去，而且 metric 默认 **0**，压过 wlan0 的 **310**。

**为什么 ping 网关通**：`192.168.31.1` 命中同网段的直连路由
（`192.168.31.0/24 dev wlan0 scope link`），根本不经过 `default`。
「网关通」是假象，不能证明网络正常。

**解法（三层，都已落地）**

| 层 | 位置 | 作用 |
|---|---|---|
| 加路由前判断 carrier | `/.lmi-setup.sh` | 只在 usb0 真连着时才加，且 `metric 100` |
| 开机清理残留 | `/.lmi-setup.sh` | 删掉指向 down 接口的 default |
| 巡检清理 | `lmi-wifi-watchdog` | 覆盖「开机插着、之后拔线」 |

```bash
# 验证
sudo grep -E "usb0|路由" /var/log/lmi-setup.log
# [s] usb0 无链路，跳过 USB 默认路由

sudo grep ROUTE /var/log/lmi-wifi-watchdog.log
# [..] ROUTE: 删除死路由 default dev usb0 (operstate=down)
```

**注意**：看门狗里的清理必须**每轮无条件执行**，不能放进故障分支。
WiFi 状态正常时它走「一切正常」分支，根本发现不了「有 IP 但没网」。

## G3. `/var/log/lmi-setup.log` 不存在，开机过程全无记录

**根因**

`/.lmi-setup.sh` 在 SSH 起来之前执行，stdout 继承自 PID 1，
而 PID 1 的 stdout 指向**已损坏的屏幕**。所有 `echo` 直接丢弃。

**解法**

脚本开头 `exec` 重定向（已加）：

```sh
SETUP_LOG=/var/log/lmi-setup.log
[ -f "$SETUP_LOG" ] && [ "$(wc -c <"$SETUP_LOG")" -gt 1048576 ] && mv "$SETUP_LOG" "$SETUP_LOG.old"
exec >>"$SETUP_LOG" 2>&1 || true
echo "======== boot $(cut -c1-8 /proc/sys/kernel/random/boot_id) uptime=$(cut -d. -f1 /proc/uptime)s ========"
```

用 **boot_id + uptime 做索引**，因为此时 RTC 还没校（时间戳是 1970，不可读）。

```bash
sudo tail -25 /var/log/lmi-setup.log
```

---

# H. Docker 与构建环境

> 本节只记录设备层问题。工程侧适配见 kernelift 仓库
> `docs/deploy-lmi-sandbox-runner.md`；完整说明见本仓库 `docs/08-docker-on-lmi.md`。

## H1. `docker exec` 看到的不是容器根

**现象**

```sh
docker exec pe sh -c 'ls /'
# init_functions.sh  newroot  ...   ← initramfs 根
```

**根因**：PID 1 用 `chroot` 切根，crun 在 exec 时 setns 后没有 chroot 到容器根。

**解法**：`nsenter -t <容器PID> -m -u -i -n -p -r -- <命令>`。
镜像自带 HEALTHCHECK 走 daemon exec，CLI 层无法拦截，只能在工程侧禁用并改外部 HTTP 探测。

**确认**：`nsenter ... hostname` 返回容器 hostname，`docker exec ... hostname` 不是。

## H2. `docker run --cpus 1` 报 `NanoCPUs can not be set`

**根因**：内核无 CFS 带宽控制，`cpu.cfs_quota_us` 不存在。

**解法**：改用 `cpuset` 钉核 + `--memory` / `--pids-limit` + 业务层单并发。

## H3. BuildKit 构建时 `apk add` 崩溃

**现象**：`signal arrived during cgo execution`；同样命令直接 `docker run alpine apk add` 正常。

**解法**：`DOCKER_BUILDKIT=0` legacy builder。改 Dockerfile 无效。

## H4. Dockerfile 里 `git clone` / pip / npm 源不可用

**现象**：GitHub 超时、清华 PyPI 超时、npmmirror 403。

**解法**：开发机下载固定 commit 源码包（含 submodule 内容）随构建上下文传入；
pip/npm 换成设备侧实测可达的源（本项目：USTC PyPI + npmjs 官方）。

---

## 速查表：症状 → 最可能的原因

| 症状 | 先查 |
|---|---|
| 黑屏 / DSI Oops | A1 `FW_LOADER_FALLBACK` |
| 固件找不到 | A2 固件必须打进 initramfs |
| 刷完不启动 | A3 ramdisk 偏移页对齐 |
| `/dev/wlan` 卡住 | A4 别用 `fs_ready`；A5 quirks |
| probe `err=-1` | A6 fwpath + ini 位置 |
| 没有驱动日志 | A7 `qdf_pidx=-1` |
| MAC 每次变 | A8 `wlan_mac.bin` |
| `reboot` 无效 | B1 `sysrq-trigger b` |
| 开机脚本不执行 | B2 用 `/.lmi-setup.sh` |
| **电脑断网** | **C1 initramfs 的 `opt router`** |
| 脚本自杀 | C2 `pkill -f` |
| 重连死循环 | C3 用 `iw` 判断关联 |
| `wpa_cli` 撒谎 | D1 用 `iw` |
| WiFi 被自己打断 | D2 幂等保护 |
| `scp` 失败 | E1 用 `cat` 管道 |
| 写 sysfs 权限拒绝 | E2 `sudo sh -c` |
| 命令找不到 | E3 PATH 缺 `/usr/local/bin` |
| 功耗高 | F3 `lmi-cpu-mode eco` |
| 电池怕充坏 | F4 `lmi-charge-guard` |
| 时间停在 1970 | G1 RTC 无备电，联网校时 |
| **WiFi 连上但没网** | **G2 `ip route get` 查死路由** |
| 开机日志没有 | G3 `exec` 重定向 |
| `docker exec` 看到 initramfs | H1 用 `nsenter -r` |
| `--cpus` 报错 | H2 内核无 CFS，改 cpuset |
| BuildKit 构建崩 | H3 `DOCKER_BUILDKIT=0` |
| 构建拉不到源码/依赖 | H4 转离线包 + 换可达镜像源 |
