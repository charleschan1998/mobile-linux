# QCA6391 WiFi 完整启动链路

> 这是本项目**最难**的部分。从「写 `/dev/wlan` 没反应」到「稳定 1200 Mbit 关联」，
> 中间踩了 6 个独立的坑，每个都能单独让整件事卡住。
> 本文按**真实的执行顺序**描述，不是按「重要性」排序 —— 因为顺序本身就是关键。

---

## 1. 硬件与软件栈

### 硬件

| 项 | 值 |
|---|---|
| 芯片 | Qualcomm **QCA6391**（WiFi 6 + BT 5.1 combo） |
| 总线 | PCIe |
| PCI ID | `17cb:1101` |
| 供电 | 由 PMIC 多路供电（`vdd-wlan-*` 系列 regulator） |
| 天线 | 2×2 MIMO，支持 2.4G / 5G |

### 软件栈（三层）

```
┌─────────────────────────────────────────────────┐
│ 用户态                                           │
│   wpa_supplicant  ←  wpa_cli / iw                │
├─────────────────────────────────────────────────┤
│ 内核：qcacld-3.0  (MAC 驱动，built-in)           │
│   hdd_*      Host Driver Data path              │
│   wlan_hdd_cfg.c   解析 WCNSS_qcom_cfg.ini       │
│   qdf_*      Common Driver Framework（含 qdf_trace）│
├─────────────────────────────────────────────────┤
│ 内核：cnss2  (平台驱动，built-in)                 │
│   cnss_wlan_register_driver()                   │
│   QMI 通道（通过 QRTR）                          │
├─────────────────────────────────────────────────┤
│ 固件（运行在 QCA6391 内部的 CPU 上）              │
│   amss20.bin   主固件                            │
│   bdwlan.e*    板级数据（按板型选一个）           │
│   m3.bin       电源管理协处理器                   │
│   Data.msc     数据通路配置                       │
└─────────────────────────────────────────────────┘
```

三层都是 **built-in**（`=y`），没有模块。这一点很重要：
没有 `insmod`，也就没有「模块加载顺序」问题，但也意味着**所有初始化都在 probe 时完成**，
出问题时没有「重试加载模块」这种简单手段。

---

## 2. 完整启动时序（冷启动，实测 ≈ 12 秒到 wlan0）

```
t=0.0s  内核启动，cnss2 probe（PCIe 枚举到 17cb:1101）
          └─ 注册 /dev/wlan 字符设备、/sys/kernel/debug/cnss/
          └─ 此时固件**尚未加载**

t≈1s    initramfs/init 挂载 rootfs，chroot，启动 dropbear
          └─ 调用 /.lmi-setup.sh

t≈2s    lmi-setup.sh → lmi-wifi-on
          ├─ mount debugfs
          ├─ echo "quirks 0x1" > control_params      ← 关键步骤 1
          ├─ echo /lib/firmware > fwpath             ← 关键步骤 2
          ├─ 启动 lmi-qrtr-ns（QRTR 名称服务）        ← 关键步骤 3
          └─ echo ON > /dev/wlan                     ← 关键步骤 4（触发）

t≈3s    hdd_driver_load()
          └─ pld_register_driver()
              └─ cnss_wlan_register_driver()

t≈4s    cnss2 通过 QMI 与固件握手
          └─ request_firmware("qca6390/amss20.bin")  ← 从**内核根**读
          └─ request_firmware("qca6390/bdwlan.e**")
          └─ request_firmware("qca6390/m3.bin")
          └─ 下载固件到芯片

t≈8s    固件启动完成，发送 FW_READY
          └─ 若 num_clients=2 则**永不发送**（见 §4）

t≈9s    qcacld probe
          └─ cfg_parse("wlan/qca_cld/WCNSS_qcom_cfg.ini")  ← 拼在 fwpath 后
          └─ hdd_initialize_mac_address()  ← 读 wlan_mac.bin
          └─ 创建 wlan0

t≈12s   wlan0 出现，ip link set up
          └─ lmi-wifi-boot 接管：wpa_supplicant → 关联 → udhcpc
```

**实测数据**（`ChanHome_5G`）：

```
Connected to 3c:cd:5d:xx:xx:xx (on wlan0)
        SSID: ChanHome_5G
        freq: 5240
        signal: -55 dBm
        tx bitrate: 1200.0 MBit/s
IP: 192.168.31.188
出网 RTT: 22-36 ms
```

---

## 3. 四个必须按顺序做的动作

`device/lmi-wifi-on` 的核心就是这四步，**顺序不能变**：

### 3.1 挂载 debugfs

```bash
mountpoint -q /sys/kernel/debug || mount -t debugfs none /sys/kernel/debug
```

`/sys/kernel/debug/cnss/` 依赖 debugfs。没挂载的话后面读不到 `control_params`。

### 3.2 清 `ENABLE_DAEMON_SUPPORT`（quirks）

```bash
echo "quirks 0x1" > /sys/kernel/debug/cnss/control_params
```

**必须在写 `/dev/wlan` 之前**。原因见 §4。

quirks 位定义：

| 位 | 名称 | 作用 | 本项目 |
|---|---|---|---|
| `0x001` | `LINK_DOWN_SELF_RECOVERY` | 链路断开后驱动自恢复 | ✅ 保留 |
| `0x100` | `ENABLE_DAEMON_SUPPORT` | 按「有 cnss-daemon」初始化，`num_clients=2` | ❌ 必须清 |

`0x101` → `0x1`。

### 3.3 设置 `fwpath`

```bash
echo /lib/firmware > /sys/module/wlan/parameters/fwpath
```

`qcacld` 里 `WLAN_INI_FILE` 定义是**相对路径**：

```c
#define WLAN_INI_FILE  "wlan/qca_cld/WCNSS_qcom_cfg.ini"
```

它会被拼在 `fwpath` 后面。`fwpath` 默认为**空字符串**，于是变成：

```
"" + "wlan/qca_cld/WCNSS_qcom_cfg.ini"
= "/wlan/qca_cld/WCNSS_qcom_cfg.ini"     ← 根目录下的 wlan/，不存在
```

设置后变成 `/lib/firmware/wlan/qca_cld/WCNSS_qcom_cfg.ini`，正确。

> ⚠️ **但只设 fwpath 不够**。这个路径是相对**内核根**的，
> 而内核根是 initramfs 的 tmpfs（见 `docs/02-boot-chain.md`）。
> 所以 ini 文件必须**打进 initramfs**，不能只放在 rootfs。

### 3.4 启动 QRTR 名称服务

```bash
setsid lmi-qrtr-ns </dev/null >/var/log/lmi-qrtr-ns.log 2>&1 &
```

QMI 走 QRTR（Qualcomm IPC Router）。cnss2 需要 QRTR 里有一个 name service
来解析服务端点。没有它，QMI 握手建不起来，固件加载会超时。

### 3.5 触发

```bash
echo ON > /dev/wlan
```

这是**唯一的正常入口**。

> ❌ 不要用 `fs_ready`：它是工厂冷启动校准（`COLD_BOOT_CAL_START`）入口，
> 进去之后驱动会 `Ignore FW ready timeout for calibration mode`，永远等不到 ready。
>
> ❌ 不要用 `dev_boot` / `powerup`：同步事件节点，坏状态下会无限阻塞。

---

## 4. 最深的一个坑：`num_clients=2`

### 现象

```
dmesg:
cnss2: host cap: num_clients: 2
（然后就没有然后了，FW_READY 永远不来）
```

`echo ON > /dev/wlan` 返回了，但 `wlan0` 不出现，dmesg 里没有任何错误。

### 根因链

```
设备树 DTS 里有 cnss-daemon-support 属性
    ↓
cnss2 probe 时读到该属性，设置 quirks |= ENABLE_DAEMON_SUPPORT (0x100)
    ↓
构造 host capability 时：num_clients = 1 (驱动自己) + 1 (daemon) = 2
    ↓
固件按 num_clients=2 初始化，等待**两个** QMI 客户端都上线才开始握手
    ↓
我们的系统里没有 cnss-daemon（那是 Android 的专有用户态程序）
    ↓
只有 1 个客户端上线 → 固件永远在等第二个 → FW_READY 永不发送
```

**死锁。而且没有任何错误日志。**

### 解法

清掉 `ENABLE_DAEMON_SUPPORT` 位，让驱动按 `num_clients=1` 初始化：

```bash
echo "quirks 0x1" > /sys/kernel/debug/cnss/control_params
```

**必须在这之前**：

```bash
echo ON > /dev/wlan    # ← 这之后再改就晚了，固件已经按 2 初始化了
```

### 验证

```bash
grep -m1 '^quirks: 0x' /sys/kernel/debug/cnss/control_params
# 期望：quirks: 0x1

dmesg | grep -i num_clients
# 期望：num_clients: 1
```

### 为什么不用「真的跑一个 cnss-daemon」

理论上可以：找到 cnss-daemon 二进制，让它连上来当第二个客户端。
但：

- 它是 Android 专有程序，依赖大量 Android 库
- 它需要 QMI 客户端库、`libqmi` 的私有扩展
- 移植成本远高于「清一个 bit」

**清 bit 是正确解法**，不是 hack。因为这个 daemon 的作用是
「在系统休眠/唤醒时协调固件」，而我们的设备**不休眠**，不需要它。

---

## 5. `err=-1` 之谜

### 现象

```
wlan: probe of 0000:01:00.0 failed with error -1
```

只有 `-1`。`-1` = `EPERM`（权限不足），但所有文件权限都是对的。

### 真相

```c
// qcacld 里的错误码转换
int qdf_status_to_os_return(QDF_STATUS status)
{
    switch (status) {
    case QDF_STATUS_SUCCESS:          return 0;
    case QDF_STATUS_E_NOMEM:          return -ENOMEM;
    case QDF_STATUS_E_INVAL:          return -EINVAL;
    case QDF_STATUS_E_TIMEOUT:        return -ETIMEDOUT;
    // ... 列了一堆
    default:
        return -1;        // ← 所有没列出的 status 都变成 -1
    }
}
```

`cfg_parse` 读不到 ini 文件时返回 `QDF_STATUS_E_FAILURE`。
**`E_FAILURE` 不在上面列出的 case 里** → 掉进 `default:` → `-1`。

于是「**文件找不到**」被伪装成了「**权限不足**」。

### 排查路径（真实走过的弯路）

1. 查文件权限 → 全对
2. 查 SELinux/AppArmor → 没启用
3. 查 capabilities → root 有一切
4. 查是不是 PCIe 权限 → 不是
5. 加 printk 到 `qdf_status_to_os_return` 的 `default:` 分支
   → **看到真实 status 是 `E_FAILURE`**
6. 顺着 `E_FAILURE` 找到 `cfg_parse` → ini 文件路径不对
7. 找到 `fwpath` 为空 → 设置 fwpath
8. **还是失败** → 发现 ini 在 rootfs 里，内核看不见 → 打进 initramfs

**第 5 步是转折点。前 4 步全是浪费。**

### 教训

见 `docs/LESSONS.md` 第 2 条：错误码会说谎。

---

## 6. 固件清单

必须打进 **initramfs** 的（路径相对内核根）：

```
lib/firmware/
├── qca6390/                      ← 注意是 6390，不是 6391
│   ├── amss20.bin        (4.2 MB)  主固件
│   ├── bdwlan.e01 ~ e25  (60 KB each)  板级数据，驱动按板型选
│   ├── m3.bin            (264 KB)  电源管理协处理器
│   └── Data.msc          (632 KB)  数据通路配置
└── wlan/qca_cld/
    ├── WCNSS_qcom_cfg.ini           驱动配置（必需）
    ├── wlan_mac.bin                 MAC 地址（本项目新增）
    └── *.bin                        其他
```

**为什么是 `qca6390` 目录**：QCA6391 复用 QCA6390 的固件包，
驱动里写死的路径就是 `qca6390`。改成 `qca6391` 会找不到。

**打包方法**：

```bash
python3 tools/image/cpio-add-tree.py \
    --cpio ramdisk.bin \
    --srcdir firmware/fw \
    --dest lib/firmware \
    --out ramdisk-new.bin
```

脚本会逐字节自检，确保原有条目没被破坏。

---

## 7. MAC 地址固化

### 问题

每次开机 MAC 都变，路由器上的 `MAC → IP` 静态绑定失效，SSH 连不上。

### 根因

`hdd_initialize_mac_address()` 有四级来源，全失败则随机：

```
1. nv_mac_addr（QMI/NV 分区）      → 没有 QMI 客户端，拿不到
2. platform driver 提供            → 未配置
3. wlan_mac.bin 文件               → 文件不存在
4. qdf_get_random_bytes()          → 随机 ← 实际走到这里
```

### 解法

创建 `wlan_mac.bin`：

```
Intf0MacAddress=00EBDA66D684
END
```

**格式要求**：

- 12 位十六进制，**无冒号无分隔**
- 必须以 `END` 单独一行结尾
- 权限 644

**放置位置**：`lib/firmware/wlan/qca_cld/wlan_mac.bin`（initramfs 内）

### 验证

```bash
dmesg | grep -i 'mac address'
# 期望：using MAC address from wlan_mac.bin

ip link show wlan0 | grep ether
# 期望：link/ether 00:eb:da:66:d6:84
```

### 为什么这很重要

路由器上做了静态绑定：

```
00:EB:DA:66:D6:84  →  192.168.31.188
```

MAC 一变，绑定就废了，设备会拿到随机 IP，SSH 直接失联。
**这是「设备能不能被找到」的问题，不是「好不好看」的问题。**

---

## 8. 连接管理

### 8.1 不用 `wpa_cli` 判断状态

```bash
# ❌ 不可靠
wpa_cli -i wlan0 status | grep wpa_state=COMPLETED

# ✅ 可靠
iw dev wlan0 link | grep -q '^Connected to'
```

`wpa_cli` 依赖 `ctrl_interface` 的 UNIX socket，在非标准环境下
socket 路径/权限容易不匹配；更常见的是 supplicant 状态机与驱动状态不同步
（supplicant 认为握手完成，但驱动侧已断开）。

`iw` 直接读 nl80211，反映驱动/固件真实状态。

### 8.2 判断「真的连好了」

必须同时满足：

1. **已关联**：`iw dev wlan0 link` 有 `Connected to`
2. **有 IP**：`ip -4 addr show wlan0` 有 `inet `

只看有 IP 会误判 —— 断开后旧 IP 仍挂在接口上（内核不会因链路断就删地址）。

### 8.3 重连前清残留

```bash
ip addr flush dev wlan0
```

否则 `udhcpc` 可能因为「已有地址」而直接返回，拿不到新租约。

### 8.4 完整的连接脚本逻辑

`device/lmi-wifi-connect`：

```
1. 若已关联且有 IP  → 直接返回 0（幂等）
2. 若已有 wpa_supplicant → 先 kill
3. 写临时 wpa_supplicant.conf（ctrl_interface=/var/run/wpa_supplicant）
4. wpa_supplicant -B -i wlan0 -D nl80211 -c <conf>
5. 轮询 iw dev wlan0 link，最多等 15 秒
6. 关联成功 → udhcpc -i wlan0 -t 5 -T 3
7. 验证拿到 IP
```

---

## 9. 看门狗（断线自愈）

`device/lmi-wifi-watchdog`：

```
启动延迟 90s（等 wifi-boot 先完成，避免双份 supplicant）
循环间隔 20s

每轮检查：
  ① wlan0 接口不存在？
     → lmi-wifi-on（重新初始化驱动）

  ② 接口在，但 iw 显示未关联？
     → 连续 2 次才动作（避免抖动误判）
     → lmi-wifi-connect

  ③ 已关联，但没有 IP？
     → udhcpc

指数退避：20s × 连续失败次数，上限 300s
日志：/var/log/lmi-wifi-watchdog.log
```

### 为什么要有三级

因为故障的「层」不同：

| 故障层 | 表现 | 恢复动作 |
|---|---|---|
| 驱动/固件崩了 | `wlan0` 消失 | 重新 `echo ON` |
| 关联掉了 | 接口在，`iw` 说 Not connected | 重跑 supplicant |
| DHCP 掉了 | 关联正常，没 IP | 重跑 udhcpc |

只用一种恢复手段（比如永远重连）会在「驱动崩了」时无效 ——
因为 `wlan0` 都不存在，重连脚本第一步就失败。

### 实测

```
2026-12-12 手动断开关联
watchdog: 检测到未关联 (1/2)
watchdog: 检测到未关联 (2/2) → 触发重连
watchdog: RECOVERED  (关联恢复，IP 恢复)
```

---

## 10. 排查清单（WiFi 起不来时按顺序查）

```bash
# ① PCIe 枚举到了吗
lspci -nn | grep 17cb
# 期望：01:00.0 Network controller [0280]: Qualcomm ... [17cb:1101]

# ② /dev/wlan 存在吗
ls -l /dev/wlan

# ③ debugfs 挂了吗
mountpoint /sys/kernel/debug

# ④ quirks 清了吗
grep -m1 '^quirks: 0x' /sys/kernel/debug/cnss/control_params
# 期望：0x1

# ⑤ num_clients 是 1 吗
dmesg | grep -i num_clients

# ⑥ 固件在**内核根**里吗（不是 chroot 后的视图）
sudo ls /proc/1/root/lib/firmware/qca6390/amss20.bin
sudo ls /proc/1/root/lib/firmware/wlan/qca_cld/WCNSS_qcom_cfg.ini

# ⑦ fwpath 设了吗
cat /sys/module/wlan/parameters/fwpath
# 期望：/lib/firmware

# ⑧ qrtr-ns 在跑吗
pidof lmi-qrtr-ns

# ⑨ 固件加载成功了吗
dmesg | grep -iE 'fw_ready|firmware.*load|qca6390'

# ⑩ wlan0 出现了吗
ip link show wlan0

# ⑪ 关联上了吗
iw dev wlan0 link

# ⑫ 有 IP 吗
ip -4 addr show wlan0

# ⑬ 能出网吗
ping -c3 192.168.31.1
ping -c3 223.5.5.5
nslookup baidu.com
```

**⑨ 之后还失败，去看 `docs/TROUBLESHOOTING.md` 的 A6/A7。**
**⑥ 失败 = 固件没打进 initramfs，这是最常见的错误。**
