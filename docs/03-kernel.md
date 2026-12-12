# 内核配置与编译

---

## 1. 内核源码

| 项 | 值 |
|---|---|
| 仓库 | `android_kernel_xiaomi_sm8250`（小米开源 downstream） |
| commit | `a5b3099017ae581aae8bf597b2f9c8c765026af1` |
| 版本 | **4.19**（Android 11 基线） |
| 架构 | arm64 |

> 这是 **downstream 内核**（高通 BSP + 小米适配），不是主线。
> 优点：QCA6391、PMIC、UFS 等驱动齐全，开箱能用。
> 缺点：代码老、有大量 Android 特有逻辑（这也是很多坑的来源）。

### 获取

```bash
# 小米开源内核
git clone https://github.com/MiCode/Xiaomi_Kernel_OpenSource.git -b lmi-r-oss
cd lmi-r-oss
git checkout a5b3099017ae581aae8bf597b2f9c8c765026af1
```

或者用 pmaports 的打包配置：

```
~/.local/var/pmbootstrap/cache_git/pmaports/device/downstream/linux-xiaomi-lmi
├── config-xiaomi-lmi.aarch64     内核 .config
├── APKBUILD
└── *.patch                        需要的补丁
```

---

## 2. 编译命令

```bash
cd <kernel-src>
make O=out ARCH=arm64 LLVM=1 LLVM_IAS=1 olddefconfig
make O=out ARCH=arm64 LLVM=1 LLVM_IAS=1 -j$(nproc) KCFLAGS="-Wno-error" Image
```

| 参数 | 含义 |
|---|---|
| `ARCH=arm64` | 目标架构 |
| `LLVM=1 LLVM_IAS=1` | 用 clang + 集成汇编器（比 GCC 交叉编译省事） |
| `KCFLAGS="-Wno-error"` | **必须**，否则新版 clang 的警告会被当错误 |
| `Image` | 只编译内核镜像（不编译 dtb/modules） |

产物：`out/arch/arm64/boot/Image`

---

## 3. ★ 必须改的配置：`FW_LOADER_USER_HELPER_FALLBACK`

### 3.1 这一项决定了设备能不能启动

```
# CONFIG_FW_LOADER_USER_HELPER_FALLBACK is not set
```

### 3.2 为什么

`request_firmware()` 的正常流程是：

```
读 /lib/firmware/<name>
  ├─ 成功 → 返回
  └─ 失败 → 如果 FALLBACK=y：
              ├─ 在 /sys/class/firmware/<name>/ 创建 loading / data 节点
              ├─ 发 uevent 给用户态
              └─ **阻塞等待**用户态把 loading 写成 0
```

我们的 initramfs 里**没有 udev**，没有任何东西会去写那个 `loading`。
于是：

1. 内核死等 60 秒超时
2. 超时后返回错误
3. **DSI 显示驱动的 probe 拿到错误指针继续执行 → Oops**
4. Oops 污染 events workqueue
5. **WiFi 固件加载也一起挂掉**（因为共用同一个 workqueue）

所以这个选项不仅影响显示，还**连锁影响 WiFi**。

### 3.3 编译脚本

```bash
./tools/kernel/kbuild-fw.sh
```

脚本做的事：

1. 备份当前 `.config` 和 `Image` 到 `/tmp/`
2. `sed` 把 `CONFIG_FW_LOADER_USER_HELPER_FALLBACK=y` 改成 `is not set`
3. **校验 sed 生效**（`grep` 确认）
4. 跑 `olddefconfig`
5. **再校验一次**（防止 `olddefconfig` 又把它打开）
6. 编译 `Image`
7. 打印 md5 和版本串

第 5 步很重要：`olddefconfig` 会根据依赖关系重新计算配置，
**有可能把你刚关掉的选项又打开**（如果别的选项 `select` 了它）。
所以必须二次校验。

### 3.4 验证

```bash
# 在设备上（如果开了 IKCONFIG）
zcat /proc/config.gz | grep FW_LOADER

# 期望
CONFIG_FW_LOADER=y
CONFIG_FW_LOADER_USER_HELPER=y
# CONFIG_FW_LOADER_USER_HELPER_FALLBACK is not set
```

> `USER_HELPER` 可以留（`=y`），只有 `USER_HELPER_FALLBACK` 必须关。
> 前者只在显式要求时才用用户态；后者是「找不到就偷偷回落」，正是致命的。

---

## 4. 其他相关配置

### 4.1 固件加载

```
CONFIG_FW_LOADER=y
CONFIG_EXTRA_FIRMWARE=""          # 不用编译进内核，我们放 initramfs
```

### 4.2 WiFi（全部 built-in）

```
CONFIG_CNSS2=y
CONFIG_CNSS2_DEBUG=y              # 提供 /sys/kernel/debug/cnss/
CONFIG_QCA_CLD_WLAN=y             # qcacld-3.0
CONFIG_QRTR=y
CONFIG_QRTR_SMD=y
```

`CNSS2_DEBUG=y` 是必须的 —— 没有它就没有
`/sys/kernel/debug/cnss/control_params`，也就没法清 quirks（见 04-wifi §4）。

### 4.3 容器支持

```
CONFIG_NAMESPACES=y
CONFIG_NET_NS=y
CONFIG_PID_NS=y
CONFIG_IPC_NS=y
CONFIG_UTS_NS=y
CONFIG_USER_NS=y
CONFIG_CGROUPS=y
CONFIG_CGROUP_DEVICE=y
CONFIG_CGROUP_FREEZER=y
CONFIG_CGROUP_CPUACCT=y
CONFIG_MEMCG=y
CONFIG_OVERLAY_FS=y
CONFIG_VETH=y
CONFIG_BRIDGE=y
CONFIG_NETFILTER=y
CONFIG_NF_NAT=y
CONFIG_IP_NF_NAT=y
```

### 4.4 省电相关

```
CONFIG_CPU_FREQ_GOV_SCHEDUTIL=y
CONFIG_CPU_FREQ_GOV_PERFORMANCE=y
CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL=y   # 如果设了，就不用每次开机切
```

> 即使设了 `DEFAULT_GOV_SCHEDUTIL`，`cpu7` 仍会顶 max，
> 还是要显式设 `scaling_max_freq`。见 `docs/06-power.md` §3.1。

### 4.5 调试

```
CONFIG_IKCONFIG=y
CONFIG_IKCONFIG_PROC=y            # 提供 /proc/config.gz，方便回读验证
CONFIG_MAGIC_SYSRQ=y              # 提供 /proc/sysrq-trigger，重启必需
CONFIG_DEBUG_FS=y                 # cnss debugfs
```

`CONFIG_MAGIC_SYSRQ=y` 是**必须的** —— 没有它就没法重启设备
（`reboot` 命令在这台机器上不工作，见 02-boot-chain §4.2）。

---

## 5. 诊断用内核（插桩）

定位问题时用的临时内核，**定位完必须回退**。

### 5.1 `kbuild-trace.sh` — 让 `qdf_trace` 能输出

**解决的问题**：`qdf_pidx = -1` 导致 `hdd_err` 日志全部被丢弃，
dmesg 里只有 `Invalid index - -1`（见 TROUBLESHOOTING A7）。

**做法**：在 `qdf_trace` 里加判断，`qdf_pidx` 无效时回落到 `printk`。

**副作用**：日志量巨大，可能拖慢系统。只在诊断时用。

### 5.2 `kbuild-errno.sh` — 打印真实错误码

**解决的问题**：`qdf_status_to_os_return` 的 `default:` 把所有未知 status
变成 `-1`（见 TROUBLESHOOTING A6）。

**做法**：在 `default:` 分支加 `printk`，打印原始 `QDF_STATUS` 值。

**这是定位 `err=-1` 的最快手段** —— 一次就能看到真实原因。

### 5.3 `kbuild-ctx.sh` — 打印调用上下文

打印 `cfg_parse` 的入参（拼好的完整路径、fwpath 值等）。

**用来确认**：「内核到底在找哪个文件」。

### 5.4 `kbuild-instr.sh` — 通用插桩

在关键函数入口打印函数名和参数，用于「不知道问题在哪」时的广撒网。

### 5.5 `kbuild-revert.sh` / `kbuild-clean.sh`

回退到干净配置。**诊断完必须执行**，否则插桩内核会：
- 产生海量日志
- 拖慢系统（影响功耗测量）
- 可能改变时序，掩盖真实问题

---

## 6. 内核版本管理

本项目的内核版本用 `#N` 标记：

| 版本 | 说明 |
|---|---|
| `#1`–`#5` | 早期尝试，各种失败 |
| `#6` | 首次能启动 |
| `#7` | 各种插桩诊断版（trace / errno / ctx / instr） |
| **`#8`** | **干净版**：`FALLBACK=n`，所有插桩已撤，**当前使用** |

**确认设备上跑的是哪个**：

```bash
cat /proc/version
# Linux version 4.19.xxx-... (build 信息)

# 或者看 Image 的版本串
strings Image | grep -m1 'Linux version 4.19'
```

---

## 7. 编译耗时与资源

| 项 | 值 |
|---|---|
| 机器 | WSL2（`aarch64-linux-gnu-` 交叉编译，或 clang） |
| 首次全量编译 | ~25–40 分钟 |
| 增量（只改 config） | ~5–10 分钟 |
| 并行度 | `-j$(nproc)` |
| 磁盘 | 源码 ~3 GB，out ~2 GB |

**建议**：改 config 后只重编 `Image`（不编 modules / dtb），
能把时间压到 5 分钟级别。

---

## 8. 常见编译错误

| 错误 | 原因 | 解法 |
|---|---|---|
| `error: unused variable` 导致失败 | 新 clang 把警告当错误 | `KCFLAGS="-Wno-error"` |
| `aarch64-linux-gnu-gcc: not found` | 没装交叉工具链 | `apt install gcc-aarch64-linux-gnu` |
| `scripts/dtc: not found` | 需要先编 host 工具 | 先跑一次 `make defconfig` |
| `No rule to make target 'Image'` | `O=out` 目录没初始化 | 先 `make O=out ... olddefconfig` |
| `olddefconfig` 把改的选项又打开 | 有别的选项 `select` 它 | 找到那个选项一起关，或者改 defconfig |

---

## 9. 最小可复现流程

```bash
# 1. 拿源码
git clone https://github.com/MiCode/Xiaomi_Kernel_OpenSource.git -b lmi-r-oss
cd lmi-r-oss && git checkout a5b3099017ae581aae8bf597b2f9c8c765026af1

# 2. 用 pmaports 的 config
cp ~/.local/var/pmbootstrap/cache_git/pmaports/device/downstream/linux-xiaomi-lmi/config-xiaomi-lmi.aarch64 out/.config

# 3. 关 FALLBACK（关键）
sed -i 's/^CONFIG_FW_LOADER_USER_HELPER_FALLBACK=y$/# CONFIG_FW_LOADER_USER_HELPER_FALLBACK is not set/' out/.config

# 4. 校验并生成最终 config
make O=out ARCH=arm64 LLVM=1 LLVM_IAS=1 olddefconfig
grep FW_LOADER_USER_HELPER_FALLBACK out/.config   # 必须确认是 "is not set"

# 5. 编译
make O=out ARCH=arm64 LLVM=1 LLVM_IAS=1 -j$(nproc) KCFLAGS="-Wno-error" Image

# 6. 产物
ls -l out/arch/arm64/boot/Image
```

第 4 步的 `grep` **不要跳过**。这是唯一能确认「改动真的生效」的环节。
