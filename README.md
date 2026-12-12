# mobile-linux — 把坏屏 Redmi K30 Pro 改造成无头 Linux 服务器

一台屏幕摔坏、但 SoC 完好的 Redmi K30 Pro（代号 **lmi**，骁龙 865），
被改造成 7×24 运行的 Linux 服务器：无屏幕、无 Android、无 adb，
通过 **WiFi SSH** 访问，空闲功耗 **0.76 W**。

本仓库是这个改造工程的**全部可复现资料**：内核编译脚本、镜像重打包工具、
设备端守护脚本、以及踩过的每一个坑（`docs/TROUBLESHOOTING.md`）和
换来的经验（`docs/LESSONS.md`）。

```
┌─────────────────────────────────────────────────────────┐
│  Redmi K30 Pro (lmi) — 无屏 / 无 Android / 无 adb        │
│                                                          │
│  boot.img (kernel #8 + 定制 initramfs)                   │
│    └─ initramfs/init  → 挂载 rootfs → chroot             │
│         └─ /.lmi-setup.sh  (rootfs 自愈入口)             │
│              ├─ lmi-wifi-on        → 拉起 QCA6391        │
│              ├─ lmi-wifi-boot      → 连 WiFi + DHCP      │
│              ├─ lmi-wifi-watchdog  → 断线自愈            │
│              ├─ lmi-charge-guard   → 电池 40-80% 保护    │
│              └─ lmi-cpu-mode eco   → 0.76 W              │
│                                                          │
│  SSH: charleschan@192.168.31.188 (WiFi, 密钥认证)        │
└─────────────────────────────────────────────────────────┘
```

---

## 现状（实测）

| 项目 | 状态 | 数据 |
|---|---|---|
| 冷启动到 wlan0 就绪 | ✅ | ≈ 12 s |
| WiFi 关联 | ✅ | 5 GHz / 5240 MHz / -55 dBm / 1200 Mbit |
| SSH over WiFi | ✅ | 出网 RTT 22–36 ms |
| MAC 地址固化 | ✅ | `00:eb:da:66:d6:84`（写入 `wlan_mac.bin`） |
| 断线自动重连 | ✅ | 看门狗 20 s 巡检，实测 `RECOVERED` |
| 开机校时 | ✅ | 无 RTC 备电，WiFi 起来后 24 s 内 HTTP 校时完成 |
| 出网路由 | ✅ | 死路由自动清理（`usb0` linkdown 不再抢 default） |
| 拔掉 USB 独立运行 | ✅ | 纯 WiFi 供电/联网 |
| 空闲功耗 | ✅ | **0.76 W**（原 `performance` governor 为 1.98 W，−62%） |
| 电池长期插电保护 | ⚠️ | 仅温度保护（实测：40–80% 限充反而加速老化，见 `docs/TROUBLESHOOTING.md` F4） |
| Docker | ✅ | `dockerd` 自启，host 网络可见 wlan0 |
| 屏幕 | ❌ | 硬件损坏，全程无显示输出 |

---

## 硬件

| 项 | 值 |
|---|---|
| 机型 | Redmi K30 Pro（`lmi`，中国版） |
| SoC | Qualcomm SM8250 骁龙 865 |
| WiFi/BT | **QCA6391**（PCIe `17cb:1101`，`cnss2` + `qcacld-3.0` 全 built-in） |
| 电池 | 4700 mAh 双电芯，`bq2597x` 快充 + `qpnp-smb5` |
| 存储 | UFS，A/B 分区（`boot_a`/`boot_b`） |
| 故障 | 屏幕总成损坏，触摸/显示均不可用 |

---

## 快速开始

> 完整背景与踩坑过程见 `docs/`。以下是最短路径。

### 1. 编译内核（关闭 FW_LOADER_FALLBACK 是关键）

```bash
./tools/kernel/kbuild-fw.sh      # 在 WSL/Linux 里跑，产出 Image
```

内核必须 **`# CONFIG_FW_LOADER_USER_HELPER_FALLBACK is not set`**，
否则 `request_firmware()` 会走用户态 helper 并卡死/触发 DSI Oops。

### 2. 重打包 boot.img

```bash
python3 tools/image/patch-ramdisk-init.py   # 修 initramfs/init 的 DHCP 配置
python3 tools/image/cpio-add-firmware.py    # 把 wlan/qca_cld/* 打进 initramfs
python3 tools/image/repack-boot2.py --src boot.img --kernel Image --ramdisk ramdisk.bin --out new.img
```

固件**必须打进 initramfs**：设备从不 `switch_root`，PID 1 的 `/` 是 initramfs（tmpfs），
`request_firmware()` 的路径相对**内核根**，rootfs 里的 `/lib/firmware` 内核看不见。

### 3. 刷入

```bash
fastboot flash boot new.img && fastboot reboot
```

### 4. 设备端一键恢复

```bash
# rootfs 里的 /.lmi-setup.sh 开机自动执行，负责：
#   注入 SSH key、拉起 WiFi、连网、启看门狗、切 CPU eco 档
ssh charleschan@192.168.31.188 'sudo /.lmi-setup.sh'
```

### 5. 日常操作

```bash
ssh charleschan@192.168.31.188

lmi-cpu-mode eco|balanced|perf|status   # 功耗档位
lmi-wifi-watchdog status               # WiFi 健康
lmi-charge-guard status                # 电池状态
```

---

## 目录导航

```
docs/
  TROUBLESHOOTING.md   ★ 按「现象」索引的全部错误与解法（先看这个）
  LESSONS.md           ★ 方法论层面的经验教训
  01-hardware.md       硬件与分区布局
  02-boot-chain.md     启动链：AVB / boot.img / initramfs 结构
  03-kernel.md         内核配置与编译
  04-wifi.md           ★ QCA6391 完整启动链路（本项目最难的部分）
  05-networking.md     网络：DHCP 事故与 USB/WiFi 双路
  06-power.md          功耗测量与优化
  07-time-and-route.md ★ RTC 无备电 / 联网校时 / 死路由（WiFi 连上却没网）
  08-docker-on-lmi.md  ★ 设备层 Docker / 构建限制（exec 根、CFS、BuildKit、离线构建）
  *.md                 早期中文操作手册（历史存档）

tools/
  kernel/   内核编译（kbuild-*.sh）
  image/    boot.img / initramfs 重打包与校验
  diag/     设备诊断、串口/beacon、文件推送
  flash/    刷机、备份、恢复、AVB 处理
  env/      WSL 环境搭建、USB 驱动、时间同步

device/     设备端脚本（部署到 /usr/local/bin 或 /.lmi-setup.sh）
firmware/   QCA6390/6391 固件 + 固化 MAC 的 wlan_mac.bin
tests/      可复跑的验证脚本与实测结果
archive/    一次性实验脚本（保留以备追溯，非最终方案）
artifacts/  未纳入版本库的大文件清单（SHA256SUMS）
logs/       现场取证日志
```

---

## 五个最致命的坑（详见 TROUBLESHOOTING）

1. **`CONFIG_FW_LOADER_USER_HELPER_FALLBACK=y`** → 固件请求走用户态 helper，
   在无 udev 的 initramfs 里必然超时，表现为 DSI Oops / 黑屏。
2. **initramfs 的 `init` 会写 `opt router/dns`** → 每次开机把 PC 的默认路由劫持到
   `172.16.42.1`，表现为「SSH 能连但电脑上不了网」。这是历史事故的根因。
3. **`num_clients=2`** → 设备树带 `cnss-daemon-support`，驱动按双客户端初始化，
   固件永远不发 `FW_READY`，`/dev/wlan` 写入后卡住。解法：`quirks 0x1`。
4. **`qdf_status_to_os_return` 的 `default:` 返回 `-EPERM`** → 所有未知错误都被
   伪装成 `err=-1`，日志里看不出真实原因。真正的错是 ini 文件找不到。
5. **`qdf_trace` 在非 Android 下 `qdf_pidx=-1`** → `hdd_err` 全部被丢弃，
   dmesg 里只剩 `Invalid index - -1`，等于瞎着眼睛调试。

---

## 已知限制

- **无法 `reboot`**：`sudo reboot` 返回 0 但不重启。只能用
  `sudo sh -c 'sync; echo b > /proc/sysrq-trigger'`。原因见 `docs/02-boot-chain.md`。
- **PID 1 不是 systemd/openrc**：`/etc/local.d/*.start`、openrc runlevel 全部不执行，
  唯一可靠的自启入口是 `/.lmi-setup.sh`（由 initramfs 的 `init` 调用）。
- **`fs_ready` 是陷阱**：它是工厂冷启动校准入口，不是正常开机路径，别用。
- 5 GHz 发射功率未调优（当前依赖固件默认）。
- `docker exec` 看到的是 initramfs 根（PID 1 用 `chroot` 切根），需 `nsenter -r` 绕过；
  内核也没有 CFS 带宽控制，`docker run --cpus` 不可用。详见 `docs/08-docker-on-lmi.md`。
- 设备侧构建必须 `DOCKER_BUILDKIT=0`；GitHub 不可达，需在开发机准备离线源码包。

---

## 安全提示

- `device/lmi-setup.sh` 内含 SSH 公钥注入逻辑，请替换为你自己的公钥。
- `device/lmi-wifi-boot` 从 `/etc/lmi-wifi.secret` 读取 WiFi 密码（权限 600），
  该文件**不在本仓库**，需自行创建。
- `firmware/` 内是原厂二进制，仅供同型号设备修复使用。
