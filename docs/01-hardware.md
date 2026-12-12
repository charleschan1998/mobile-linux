# 硬件

---

## 1. 设备

| 项 | 值 |
|---|---|
| 型号 | Redmi K30 Pro（中国版） |
| 代号 | **`lmi`** |
| SoC | Qualcomm **SM8250**（骁龙 865） |
| 出厂系统 | MIUI 12 / Android 11（`V12.5.4.0.RJKCNXM`） |
| 存储 | UFS 3.0，128 GB |
| 内存 | 6 / 8 GB LPDDR5 |
| 电池 | 4700 mAh 双电芯 |
| 故障 | **屏幕总成损坏**（显示 + 触摸均不可用），主板完好 |

**为什么选它**：屏幕坏了但 SoC、内存、存储、WiFi 全好，
性能远超树莓派 4，功耗却相当。骁龙 865 是 arm64 主流架构，
postmarketOS / 主线内核支持度较好。

---

## 2. 关键芯片

### 2.1 SoC 内部

| 模块 | 型号 | Linux 驱动 |
|---|---|---|
| CPU | 4×Cortex-A77 + 4×Cortex-A55 | 主线 |
| GPU | Adreno 650 | `msm` / `kgsl`（用不到） |
| 显示 | DSI | `msm_dsi`（**坏屏，但驱动仍会 probe**） |
| 存储 | UFS 3.0 | `ufshcd` |
| USB | DWC3 | `dwc3-qcom` |
| 电源 | PM8150 / PM8150B / PM8150L | `qpnp-*` |

### 2.2 WiFi / 蓝牙

| 项 | 值 |
|---|---|
| 芯片 | **QCA6391** |
| 总线 | PCIe |
| PCI ID | `17cb:1101` |
| 驱动 | `cnss2`（平台）+ `qcacld-3.0`（MAC），**全部 built-in** |
| 固件 | `qca6390/*`（注意目录名是 6390） |

```bash
# 确认枚举
lspci -nn | grep 17cb
# 01:00.0 Network controller [0280]: Qualcomm Technologies, Inc Device [17cb:1101]
```

### 2.3 充电

| 项 | 值 |
|---|---|
| 主充电 IC | `qpnp-smb5`（PM8150B 内部） |
| 快充 IC | `bq2597x`（TI，并联充电） |
| 电池节点 | `/sys/class/power_supply/battery/` |

---

## 3. CPU 拓扑（省电优化的依据）

| 簇 | CPU | 架构 | 最高频 | 说明 |
|---|---|---|---|---|
| 小核 | cpu0–3 | Cortex-A55 | 1.8 GHz | 日常、省电 |
| 大核 | cpu4–6 | Cortex-A77 | 2.42 GHz | 中等负载 |
| 超大核 | **cpu7** | Cortex-A77 | 2.84 GHz | prime，**需单独限频** |

```bash
# 查看
for c in 0 4 7; do
    echo "cpu$c: $(cat /sys/devices/system/cpu/cpu$c/cpufreq/scaling_governor) \
$(cat /sys/devices/system/cpu/cpu$c/cpufreq/scaling_max_freq)"
done
```

**为什么 cpu7 特殊**：调度器倾向于把任务扔给最强的核，
prime 核一被唤醒就跳到最高频。即使负载 1%，它也会反复冲高，
导致平均功耗下不来。所以省电必须**显式**设 `scaling_max_freq`，
不能只改 governor。

详见 `docs/06-power.md`。

---

## 4. 分区

A/B 双分区布局，详见 `docs/02-boot-chain.md`。

```bash
ls -l /dev/block/by-name/ | head -30
```

关键分区：

| 分区 | 内容 | 我们是否动 |
|---|---|---|
| `boot_a` / `boot_b` | 内核 + initramfs | ✅ **刷这里** |
| `dtbo_a` / `dtbo_b` | 设备树覆盖 | 未动 |
| `vbmeta_a` / `vbmeta_b` | AVB 元数据 | 未动（保留结构） |
| `super` | 动态分区（system/vendor） | 未动 |
| `userdata` | 用户数据 | 未动 |

---

## 5. 电源节点

```bash
ls /sys/class/power_supply/
# batt_verify  battery  bms  bq2597x-standalone  dc  main  pc_port  usb
```

### 5.1 常用节点

| 节点 | 含义 | 单位 |
|---|---|---|
| `battery/capacity` | 电量百分比 | % |
| `battery/status` | `Charging`/`Discharging`/`Full`/`Not charging` | — |
| `battery/voltage_now` | 电压 | µV |
| `battery/current_now` | 电流，**正=放电 负=充电** | µA |
| `battery/temp` | 温度 | 0.1 °C |
| `battery/health` | `Good`/`Fair`/`Poor` | — |
| `battery/battery_charging_enabled` | 充电总开关（**可写**） | 0/1 |
| `battery/recharge_soc` | 重充阈值（**只读**，值 99） | % |
| `usb/online` | USB 有电 | 0/1 |
| `pc_port/online` | 对端是电脑 | 0/1 |

### 5.2 判断供电来源

| `usb/online` | `pc_port/online` | 结论 |
|---|---|---|
| 1 | 1 | 接电脑（可传数据） |
| 1 | 0 | 纯充电器 |
| 0 | 0 | 没插 |

### 5.3 电池保护的限制

`recharge_soc` 是**只读**的（`-r--r--r--`），值 `99`。
这意味着**改不了硬件层的「掉到多少才重充」阈值** ——
出厂设定是「掉到 99% 就重充」，即长期插电时会一直在 99–100% 之间循环。

这是最伤电池的状态（长期高电压 + 频繁微充）。

**只能用软件限充**：`battery_charging_enabled`（可写）。
详见 `device/lmi-charge-guard` 和 `docs/TROUBLESHOOTING.md` F4。

---

## 6. 散热

```bash
# 所有 thermal zone
for z in /sys/class/thermal/thermal_zone*; do
    printf "%-24s %s\n" "$(cat $z/type 2>/dev/null)" "$(cat $z/temp 2>/dev/null)"
done
```

实测（`lmi-cpu-mode eco`，空闲）：

| 位置 | 温度 |
|---|---|
| cpu-1-3 | 43 °C |
| 电池 | 32 °C |

`perf` 档下 cpu-1-3 会到 56 °C。

**安全范围**：SoC < 70 °C，电池 < 42 °C（充电时）。

---

## 7. 屏幕损坏带来的影响

### 7.1 好的一面

- **省电**：没有背光、没有 GPU 合成
- 不用处理显示相关的问题

### 7.2 坏的一面

- **完全看不到启动过程**：内核 panic、bootloader 错误、fastboot 界面，全都看不见
- **无法交互**：不能进 recovery 点菜单、不能输密码
- **调试只能靠网络**：设备起来之前完全黑盒

### 7.3 应对：建立「盲操作」能力

| 需求 | 手段 |
|---|---|
| 知道内核起来了 | 网络 beacon（`tools/diag/boot-beacon.py`） |
| 知道走到哪一步了 | 串口（需拆机焊线，本项目未做） |
| 进 fastboot | 音量下 + 电源，**盲按**，靠 PC 侧 `fastboot devices` 确认 |
| 进 recovery | 音量上 + 电源，盲按 |
| 强制重启 | 长按电源 10 秒 |

> **DSI 驱动仍会 probe**（虽然屏幕坏了），所以内核启动时
> 显示子系统的固件请求失败**仍然会导致 Oops**。
> 这就是为什么必须关掉 `FW_LOADER_USER_HELPER_FALLBACK`（见 A1）。

---

## 8. 硬件层面的风险

| 风险 | 说明 | 缓解 |
|---|---|---|
| 电池鼓包 | 长期满电 + 高温 | `lmi-charge-guard`（40–80%） |
| 过热 | 无风扇，靠机身散热 | eco 档（43 °C），不要贴墙放 |
| USB 口磨损 | 长期插拔 | 主要用 WiFi，USB 只做备用 |
| 突然断电 | 无 UPS | 电池本身就是 UPS（这就是保留电池的理由） |
| 屏幕排线 | 已损坏，不影响主板 | — |

> **保留电池而不是拆掉直供**：电池在这里充当了**天然 UPS**。
> 断电时设备还能撑几小时，SSH 不断。这是无屏服务器的一个重要优势。
