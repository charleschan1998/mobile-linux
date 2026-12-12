# CHANGELOG

本项目从「坏屏手机」到「稳定 WiFi 服务器」的完整历程。
按阶段记录**做了什么**和**为什么**，技术细节见 `docs/`。

---

## 阶段 0：可行性验证（12-09）

- 确认主板完好、可进 fastboot、可解锁
- 确认 SoC 为 SM8250，代号 `lmi`
- 确认屏幕完全无显示（后续所有操作都是"盲操作"）
- 建立观测手段：网络 beacon（`tools/diag/boot-beacon.py`）

**难点**：全程看不到屏幕，只能靠 PC 侧信号判断设备状态。

---

## 阶段 1：刷入 Linux（12-10）

- 用 postmarketOS 的 `pmaports` 配置交叉编译内核
- 构造 boot.img（kernel + initramfs），处理 AVB
- 首次启动成功，但**WiFi 完全不可用**

**踩坑**：
- boot.img 重打包时 ramdisk 偏移差 16 字节（未按页对齐）→ 不启动
- AVB footer 缺失导致 bootloader 拒绝启动

产出：`tools/image/repack-boot2.py`、`tools/flash/*`

---

## 阶段 2：解决 DSI Oops（12-11 上）

**现象**：内核起来就 Oops，串口最后一行是 `request_firmware`。

**根因**：`CONFIG_FW_LOADER_USER_HELPER_FALLBACK=y`，
固件请求回落到用户态 helper，initramfs 里没有 udev，死等 60 秒超时，
DSI 驱动拿到错误指针继续执行 → Oops，并污染 events workqueue（连带 WiFi 也挂）。

**解法**：关掉该选项，重新编译内核。

产出：`tools/kernel/kbuild-fw.sh`

---

## 阶段 3：攻克 QCA6391（12-11 下 – 12-12 上）

这是整个项目最长的阶段，**六个独立的坑串联**：

| # | 坑 | 解法 |
|---|---|---|
| 1 | 固件在 rootfs 但内核读不到 | 打进 initramfs（内核根 ≠ 进程根） |
| 2 | `fs_ready` 写入后卡住 | 它是工厂校准入口，正常路径是 `echo ON > /dev/wlan` |
| 3 | `num_clients=2`，FW_READY 永不来 | `echo "quirks 0x1" > control_params` |
| 4 | `probe failed with error -1` | 真实是 ini 找不到，被 `default:` 伪装成 EPERM |
| 5 | dmesg 无任何驱动日志 | `qdf_pidx=-1` 导致 `qdf_trace` 全丢 |
| 6 | MAC 每次开机随机 | 提供 `wlan_mac.bin` |

**关键突破**：给 `qdf_status_to_os_return` 的 `default:` 分支加 printk，
一次就看到真实 status 是 `E_FAILURE`（而不是权限问题）。
在此之前的所有猜测都是浪费时间。

产出：
- `device/lmi-wifi-on`
- `tools/kernel/kbuild-trace.sh` / `kbuild-errno.sh` / `kbuild-ctx.sh`（诊断用）
- `firmware/fw/wlan/qca_cld/wlan_mac.bin`

---

## 阶段 4：★ DHCP 事故与根治（12-12 中）

**事故**：用户正在打游戏，电脑突然全网断线。

> 「你在做什么，导致我游戏的网络一直断啊」

**根因**：initramfs 的 `/init`（第 76–92 行）生成 `/tmp/udhcpd.conf`，
内含 `opt router 172.16.42.1` 和 `opt dns 172.16.42.1`。
Windows 的 USB 网卡拿到租约后，把默认路由和 DNS 全改到手机，
而手机没有 NAT → 全网断。

**为什么改了没用**：我改的是 rootfs 里的 `/etc/local.d/lmi-usbnet.start`，
但 openrc 从未 boot，且真正写配置的代码在 initramfs 里。

**解法**：二进制补丁 initramfs 的 `init`，只替换这一个条目，
其余 315 个条目逐字节不变。

产出：`tools/image/patch-ramdisk-init.py`

**这是本项目最重要的一次教训**：见 `docs/LESSONS.md` 第 10 条。

---

## 阶段 5：WiFi 稳定化（12-12 下）

- `lmi-wifi-boot`：开机自动连接（从 `/etc/lmi-wifi.secret` 读凭据）
- `lmi-wifi-connect`：用 `iw` 而非 `wpa_cli` 判断关联
- `lmi-wifi-watchdog`：三级恢复（接口消失 / 未关联 / 无 IP），实测自愈成功
- 修正「有残留 IP 就当已连接」的死循环

**实测**：
- 冷启动 12 s 出 wlan0，2 s 关联
- 5 GHz / 5240 MHz / -55 dBm / 1200 Mbit
- 拔掉 USB 后 WiFi 独立可用

产出：`device/lmi-wifi-{boot,connect,watchdog}`

---

## 阶段 6：功耗优化（12-12 晚）

**问题**：空闲功耗 1.98 W，cpu-1-3 温度 56 °C。

**根因**：内核默认 `governor=performance`，8 核全锁最高频。
且 `cpu7`（prime）在 `schedutil` 下仍会顶 max，必须显式限频。

**结果**：

| 档位 | 功耗 | 温度 |
|---|---|---|
| perf | 1.98 W | 56 °C |
| balanced | 1.16 W | — |
| **eco** | **0.76 W** | **43 °C** |

降幅 **62%**。

产出：`device/lmi-cpu-mode`

---

## 阶段 7：电池保护（12-12 深夜）

**最初设计**：40–80% 限充（业界常规做法）。

**实测推翻了它**：

```
停充后 current_now = +116 mA（放电），电压从 4.31V 掉到 4.15V
→ 插着充电器，但设备在吃电池，不走 VBUS
```

推算代价：80%→40% 需 16 小时，一天 1.3 次循环，**一年 480 次**
→ 一年衰减 20%，**比满电（10–15%/年）更糟**。

**改为温度保护**：≥42 °C 停充，≤38 °C 恢复。
本机 29–32 °C，正常永不触发。

产出：`device/lmi-charge-guard`（temp 模式默认，window 模式可选）

---

## 阶段 8：文档与固化（12-12）

- 归档 325 个脚本/日志到 `mobile-linux/`
- 编写完整文档：启动链、内核、WiFi、网络、功耗、错误大全、经验教训
- 编写可复跑验证脚本（`tests/verify-*.sh`），本机 **25 项全通过**
- 实证修正两处早期误判：
  - PID 1 的根是 initramfs（`/proc/1/mountinfo` 证据）
  - `/etc/inittab` 存在但从未被读取

---

## 阶段 9：设备 Docker / 构建限制归档（12-13）

在设备上部署 kernelift 的 sandbox-runner 时，暴露出四个设备层问题：
`docker exec` 落进 initramfs 根、内核无 CFS 带宽控制、
BuildKit 在 `apk add` 阶段 cgo 崩溃、GitHub / 国内镜像在该网络不可达。

这些属于设备层问题，与具体业务工程无关，因此归档到本仓库；
runner 的工程适配（shim / compose / nsjail 策略 / E2E）留在 kernelift 仓库。

产出：`docs/08-docker-on-lmi.md`、`docs/TROUBLESHOOTING.md` H 类、
`docs/LESSONS.md` 第 15–16 条。

---

## 未完成 / 可选

| 项 | 说明 |
|---|---|
| 5 GHz 发射功率调优 | 当前依赖固件默认值 |
| cnss-daemon 移植 | 已用 `quirks 0x1` 绕过，无需 |
| 串口调试 | 需拆机焊线，未做 |
| USB 网段残留路由清理 | 无实际影响，保留作为备用通道 |

---

## 时间线概览

```
12-09  可行性验证
12-10  首次启动（无 WiFi）
12-11  DSI Oops 修复
12-11~12  QCA6391 六连坑
12-12  DHCP 事故与根治
12-12  WiFi 稳定化 + 看门狗
12-12  功耗 1.98W → 0.76W
12-12  电池策略实测与修正
12-12  文档固化
```

**总耗时**：4 天（含两次严重事故的排查）
**有效技术攻关时间**：约 40%
**其余**：认知偏差（假设错了执行层）、错误码误导、环境问题
