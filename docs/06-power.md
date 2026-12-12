# 功耗测量与优化：1.98 W → 0.76 W

---

## 1. 怎么测

### 1.1 电池侧功率（推荐，无需外部仪器）

```bash
V=$(cat /sys/class/power_supply/battery/voltage_now)   # µV
I=$(cat /sys/class/power_supply/battery/current_now)   # µA
awk -v v="$V" -v i="$I" 'BEGIN{printf "%.2f W\n", v*i/1e12}'
```

**符号约定**（重要，容易搞反）：

```
current_now > 0  →  放电（电池输出）
current_now < 0  →  充电（电流灌进电池）
```

单位是 **µA**（微安），`voltage_now` 是 **µV**（微伏）。
所以 `V * I / 1e12` 得到瓦特。

### 1.2 采样脚本

```bash
#!/bin/sh
# 连续采样 10 次，每次间隔 5 秒，算平均
sum=0; n=0
for i in $(seq 10); do
    V=$(cat /sys/class/power_supply/battery/voltage_now)
    I=$(cat /sys/class/power_supply/battery/current_now)
    W=$(awk -v v="$V" -v i="$I" 'BEGIN{printf "%.3f", v*i/1e12}')
    echo "$(date +%T)  ${W} W  (V=${V}uV I=${I}uA)"
    sum=$(awk -v s="$sum" -v w="$W" 'BEGIN{printf "%.3f", s+w}')
    n=$((n+1))
    sleep 5
done
awk -v s="$sum" -v n="$n" 'BEGIN{printf "平均 %.3f W\n", s/n}'
```

### 1.3 测量注意事项

- **必须在「插充电器」状态下测放电功率？不行。**
  插电时 `current_now` 会反映充电电流，不是系统功耗。
  正确做法：**拔掉充电器，纯电池供电**，等系统稳定 30 秒再测。
- 关掉 WiFi 传输（不要同时 scp 大文件）会影响结果
- 屏幕本来就是坏的，省了「屏幕功耗」这个变量
- 温度会影响漏电，测的时候记一下 `temp`

---

## 2. 优化前后

| 档位 | governor | 大核 max_freq | 功耗 | cpu-1-3 温度 |
|---|---|---|---|---|
| 原始（内核默认） | `performance` | 全部最高 | **1.98 W** | 56 °C |
| balanced | `schedutil` | 1804 MHz | 1.16 W | — |
| **eco（当前默认）** | `schedutil` | 940 MHz | **0.76 W** | **43 °C** |

**降幅 62%**，温度降 13 °C。

---

## 3. 根因：`performance` governor

内核配置里默认 governor 是 `performance`，意思是
**把 CPU 频率锁在最高，永不降频**，不管有没有活干。

对一个「7×24 待机、偶尔 SSH 进去看看」的服务器来说，这是纯浪费：

```
8 个核 × 最高频 × 空转 = 1.98 W
```

骁龙 865 的 CPU 拓扑：

| 簇 | CPU | 最高频 | 角色 |
|---|---|---|---|
| 小核 | cpu0-3 | 1.8 GHz | 省电，日常 |
| 大核 | cpu4-6 | 2.42 GHz | 中等负载 |
| 超大核 | cpu7 | 2.84 GHz | 峰值（prime） |

### 3.1 换成 `schedutil` 还不够

`governor=schedutil` 会按负载调频，但有一个坑：

**`cpu7`（prime 核）在 `schedutil` 下仍然会顶到 `max`。**

因为调度器倾向于把任务扔给「最强的核」，而 prime 核一被唤醒就跳到最高频。
即使负载只有 1%，它也会短暂冲到 2.84 GHz，反复冲 → 平均功耗下不来。

所以必须**显式限制 `scaling_max_freq`**，不能只改 governor。

### 3.2 写 sysfs 的正确姿势

```bash
# ❌ 错：重定向由当前 shell 执行，sudo 只管 echo
sudo echo 940000 > /sys/devices/system/cpu/cpu4/cpufreq/scaling_max_freq
# sh: can't create ...: Permission denied

# ✅ 对：整个重定向交给 root shell
sudo sh -c 'echo 940000 > /sys/devices/system/cpu/cpu4/cpufreq/scaling_max_freq'

# ✅ 或者用 tee
echo 940000 | sudo tee /sys/devices/system/cpu/cpu4/cpufreq/scaling_max_freq
```

---

## 4. `lmi-cpu-mode` 用法

```bash
lmi-cpu-mode eco        # schedutil + 大核 940 MHz    -> 0.76 W
lmi-cpu-mode balanced   # schedutil + 大核 1804 MHz   -> 1.16 W
lmi-cpu-mode perf       # performance 全速            -> 1.98 W
lmi-cpu-mode status     # 查看当前每一档的实际值
```

### 各档位参数

| 参数 | eco | balanced | perf |
|---|---|---|---|
| governor（全部核） | `schedutil` | `schedutil` | `performance` |
| cpu0-3 max_freq | 940 MHz | 1804 MHz | 最高 |
| cpu4-6 max_freq | 940 MHz | 1804 MHz | 最高 |
| cpu7 max_freq | 940 MHz | 1804 MHz | 最高 |

> **注意**：`perf` 档不是「恢复默认」，它是显式设成 `performance`。
> 内核默认就是 `performance`，所以「什么都不做」= perf 档 = 1.98 W。
> **这就是为什么必须显式切 eco，不能指望它自己省电。**

### 验证

```bash
lmi-cpu-mode status
# 应该看到每个 cpu 的 governor 和 scaling_max_freq
# eco 档期望：schedutil / 940000
```

**关键**：切完之后**读回来确认**，不要相信写入成功。
有些平台会把超出范围的值 clamp 回边界值。

---

## 5. 持久化

`/.lmi-setup.sh` 末尾（开机自动执行）：

```sh
if [ -x /usr/local/bin/lmi-cpu-mode ]; then
    /usr/local/bin/lmi-cpu-mode eco
fi
```

**必须用绝对路径**。登录 shell 的 `PATH` 只有 `/usr/bin:/bin`，
不含 `/usr/local/bin`。写 `lmi-cpu-mode eco` 会**静默失败**
（命令找不到，但脚本继续执行，日志里什么都不显示）。

见 `docs/TROUBLESHOOTING.md` E3。

---

## 6. 什么时候需要切回高性能

| 场景 | 建议档位 |
|---|---|
| 日常待机、SSH 运维 | eco |
| 编译内核（在设备上） | balanced 或 perf |
| Docker 跑重负载容器 | balanced |
| 长时间文件传输 | balanced（WiFi 吞吐受 CPU 影响） |
| 跑 benchmark | perf |

切换是**即时生效**的，不需要重启：

```bash
lmi-cpu-mode balanced
# 干完活
lmi-cpu-mode eco
```

---

## 7. 还能再省吗

理论上可以，但收益递减，且增加风险：

| 手段 | 预期收益 | 风险 |
|---|---|---|
| 关掉未使用的 CPU 核（`echo 0 > cpuN/online`） | 0.05–0.1 W | 调度异常、唤醒延迟 |
| WiFi 省电模式（`iw dev wlan0 set power_save on`） | 0.1–0.2 W | **延迟升高、易掉线** |
| 降低 WiFi 发射功率 | 0.05 W | 信号变差、易断 |
| 关闭 Docker（不用时） | 0.05 W | 失去功能 |
| 内存降频 | 未知 | 需要改 DTS，风险高 |

**本项目没做这些**，因为：

1. 0.76 W 已经足够低（一年电费约 6.7 度）
2. WiFi 省电模式会显著增加延迟和掉线率，**得不偿失**
3. 「稳定」比「再省 0.1 W」重要

> **判断标准**：优化到「不影响可靠性」为止。
> 0.76 W 的设备，再省 10% 也才 0.076 W，
> 但如果因此掉线一次，损失的时间远超省下的电。

---

## 8. 温度

```bash
# CPU 温度（多个 thermal zone）
for z in /sys/class/thermal/thermal_zone*/; do
    printf "%s %s %s\n" "$(cat $z/type)" "$(cat $z/temp)" "$(cat $z/../../../power_supply/battery/temp 2>/dev/null)"
done

# 电池温度（0.1°C）
cat /sys/class/power_supply/battery/temp
```

**实测**：

| 档位 | cpu-1-3 | 电池 |
|---|---|---|
| perf | 56 °C | 32 °C |
| eco | 43 °C | 32 °C |

43 °C 对长期运行的 ARM SoC 来说很健康（一般 < 70 °C 都安全）。
电池 32 °C 也正常（充电时 < 42 °C）。

---

## 9. 长期插电的电池保护

**结论：保持插电，但不要限充到 40–80%。** 实测数据推翻了常规做法。

完整记录见 `docs/TROUBLESHOOTING.md` F4，这里只列关键数字：

| 事实 | 数据 |
|---|---|
| 停充后（`charging_enabled=0`）设备由谁供电 | **电池**，116 mA 放电 |
| 80% → 40% 耗时 | 16 小时 |
| 单次循环 | 18 小时（含 2 小时充电） |
| 每天循环 | **1.3 次** |
| 每年循环 | **≈ 480 次** |
| 锂电池 500 次循环后 | 容量 ≈ 80% |

**所以 40–80% 窗口 = 一年衰减 20%，比满电（10–15%/年）更糟。**

原因：`voltage_max`、`constant_charge_current`、`recharge_soc` **全部只读**，
无法降低充电截止电压，也就无法实现「停在 60% 且由充电器供电」。

### 最终策略：只做温度保护

```bash
lmi-charge-guard status
```

```
模式         : temp
容量         : 80%
温度         : 292 (29.2 C)
充电开关     : 1
电流         : -1016601 uA (正=放电 负=充电)
温度阈值     : 420 停 / 380 恢复 (0.1C)
守护进程     : running (pid 7494)
```

- 平时正常充满，不干预
- 电池 ≥ 42 °C 停充，≤ 38 °C 恢复（滞回）
- 读取异常 → 恢复充电（fail-safe）

本机温度 29–32 °C，**正常永不触发**，只是保险。

### 如果确实需要窗口模式

```bash
lmi-charge-guard mode window    # 40-80%
lmi-charge-guard mode temp      # 回默认
```

适合**短期存放**（几个月不用，存 50% 比 100% 好），不适合长期运行。
