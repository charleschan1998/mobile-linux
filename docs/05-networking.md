# 网络：DHCP 事故与双通道设计

> 本文记录本项目**最严重的一次事故**：为了做 USB 网络，
> 把用户电脑的默认路由劫持了，导致他打游戏时全网断线。
> 根因藏在 initramfs 里，改 rootfs 完全无效。

---

## 1. 网络拓扑

```
                    ┌──────────────────┐
                    │  路由器           │
                    │  192.168.31.1    │
                    └────────┬─────────┘
                             │ 5GHz WiFi
                    ┌────────┴─────────┐
                    │  lmi (手机)       │
                    │  wlan0           │
                    │  192.168.31.188  │  ← 静态绑定 MAC 00:eb:da:66:d6:84
                    │                  │
                    │  usb0            │
                    │  172.16.42.1/24  │  ← 备用通道（可选）
                    └────────┬─────────┘
                             │ USB 线（可选）
                    ┌────────┴─────────┐
                    │  PC (Windows)    │
                    │  172.16.42.x     │
                    └──────────────────┘
```

**主通道**：WiFi，设备独立运行，不依赖 PC。
**备用通道**：USB，PC 直连，WiFi 挂了还能救。

---

## 2. ★ 事故复盘：`opt router` / `opt dns`

### 2.1 现象

用户报告：

> 你在做什么，导致我游戏的网络一直断啊

排查发现：

```powershell
# PC 上
> ipconfig
默认网关 . . . . . . . . . . . . : 172.16.42.1     ← 错了！
> ping baidu.com
请求超时
```

PC 的默认路由和 DNS 都被改成了 `172.16.42.1`（手机的 USB 网段），
所有流量都往手机走，而手机没有 NAT/转发 → **全网断**。

### 2.2 根因（两层）

#### 第一层：initramfs 的 `init` 在写 DHCP 配置

`initramfs/init` 第 76–92 行：

```sh
cat > /tmp/udhcpd.conf <<EOF
start 172.16.42.2
end 172.16.42.254
interface usb0
opt router 172.16.42.1
opt dns   172.16.42.1
...
EOF
udhcpd /tmp/udhcpd.conf
```

Windows 的 USB 网卡一旦从它拿到租约，就把默认路由和 DNS 改成 `172.16.42.1`。

#### 第二层：这个配置改不掉

我第一反应是改 `/etc/local.d/lmi-usbnet.start`（rootfs 里的脚本），
在里面加「清理 DHCP 配置」的逻辑。

**从未执行。**

原因（见 `docs/LESSONS.md` 第 1 条）：openrc 根本没运行，
`/etc/local.d/*.start` 是 openrc 的功能。

而真正写配置的代码在 **initramfs 的 `/init`** 里 —— 那是 tmpfs，
每次开机从 boot.img 解压出来。**改 rootfs 里的任何文件都没用。**

### 2.3 解法：二进制补丁 initramfs

```bash
python3 tools/image/patch-ramdisk-init.py \
    --in ramdisk.bin \
    --out ramdisk-new.bin
```

这个脚本的做法（关键在「只动该动的」）：

1. 以**二进制方式**打开 cpio 归档
2. 遍历条目，找到名为 `init` 的那一个
3. 解出内容，删掉含 `opt router` / `opt dns` 的行
4. 重新计算该条目的长度、补齐到 4 字节对齐
5. **其余 315 个条目逐字节原样复制**
6. 自检：对比原始和结果的条目数、每个条目的 name/size/mode

输出示例：

```
原始条目数: 316
替换条目: init (原 3842 字节 -> 新 3762 字节)
其余条目: 315 个，逐字节校验通过
输出: ramdisk-patched.cpio
```

**为什么不解压再重打包**：

`cpio` 解压→修改→重打包会改变文件顺序、inode、时间戳，
可能破坏 initramfs 里某些对顺序敏感的东西（比如早期需要先加载的固件）。
**只替换一个条目，其余不动**，是最小风险的做法。

### 2.4 验证

```bash
# ① initramfs 里确实没有了
python3 - <<'EOF'
d = open('ramdisk-patched.cpio','rb').read()
print('opt router:', d.count(b'opt router'))
print('opt dns   :', d.count(b'opt dns'))
EOF
# 期望：都是 0

# ② 刷入后，设备上确认没有 usb0 的 DHCP 服务
ssh ... 'ps w | grep -c udhcpd'
# 期望：0

# ③ PC 上确认默认路由干净
ipconfig | findstr /i "默认网关"
# 期望：只有 192.168.31.1
```

### 2.5 事后加固

```bash
# 删掉 openrc 里残留的链接（虽然 openrc 不跑，但避免以后误导）
sudo rm -f /etc/runlevels/*/unudhcpd.usb0
```

---

## 3. 双通道设计

### 3.1 为什么保留 usb0

WiFi 是主通道，但**它可能挂**（驱动崩、路由器重启、密码改了）。
如果此时没有备用通道，就只能拆机/刷机。

USB 通道的价值：**插上线就能进，不依赖任何无线**。

### 3.2 usb0 的正确配置（不发 DHCP）

```bash
# 设备侧：给 usb0 一个固定地址，但**不跑 DHCP 服务器**
ip addr add 172.16.42.1/24 dev usb0
ip link set usb0 up
```

PC 侧手动配 `172.16.42.2/24`，网关**留空**（不要设 `172.16.42.1`！）。

> **关键**：不要在这条链路上发 DHCP。
> 一旦发，Windows 就会把默认路由改过来，事故重演。
> 静态配置是唯一安全的方式。

### 3.3 残留配置的处理

开机后 `ip route` 可能看到：

```
default via 192.168.31.1 dev wlan0
default via 172.16.42.1 dev usb0 linkdown    ← 这条
172.16.42.0/24 dev usb0
```

**基本无害**：`linkdown` 的路由内核会跳过，且 metric 相同时 wlan0 在前。

想清理的话：

```bash
sudo ip route del default via 172.16.42.1 dev usb0 2>/dev/null
sudo ip addr flush dev usb0
```

本项目选择**保留**（备用通道有用）。

---

## 4. DNS 配置

设备侧 DNS 由 DHCP 下发。如果 DHCP 没下发或需要手动指定：

```bash
# /etc/resolv.conf
nameserver 192.168.31.1
nameserver 223.5.5.5
```

**注意**：如果 `/etc/resolv.conf` 是符号链接到 `/run/...`，直接写会被覆盖。
本项目直接写实体文件。

验证：

```bash
nslookup baidu.com
# 期望：能解析出 IP
```

---

## 5. 路由与转发（如需让设备当网关）

默认**不开启**转发。如果确实需要（比如让设备做 NAT 出口）：

```bash
# 开启 IPv4 转发
sudo sysctl -w net.ipv4.ip_forward=1

# NAT
sudo iptables -t nat -A POSTROUTING -o wlan0 -j MASQUERADE
sudo iptables -A FORWARD -i usb0 -o wlan0 -j ACCEPT
sudo iptables -A FORWARD -i wlan0 -o usb0 -m state --state RELATED,ESTABLISHED -j ACCEPT
```

> ⚠️ **警告**：开启转发 + NAT 会让「PC 的流量走手机」变成**可用**状态。
> 这在调试时可能有用，但在用户正常使用时是**危险**的
> —— 一旦 PC 的路由被劫持，它会「静默地」把游戏流量绕道手机，
> 增加延迟而不是完全断网，**更难被发现**。
>
> 本项目**不开启**转发。理由见 `docs/LESSONS.md` 第 10 条。

---

## 6. 网络故障速查

| 现象 | 检查 | 解法 |
|---|---|---|
| PC 默认路由变成 172.16.42.1 | `ipconfig` | 刷入 patched initramfs（§2.3） |
| 设备有 wlan0 无 IP | `iw dev wlan0 link` | `lmi-wifi-connect` |
| 有 IP 但 ping 不通网关 | `iw dev wlan0 link` 看信号 | 换 AP / 靠近路由器 |
| 能 ping IP 但不能解析域名 | `cat /etc/resolv.conf` | 手动加 nameserver |
| SSH 连不上但 ping 通 | `ps w \| grep dropbear` | 启动 dropbear |
| 出网延迟高（>100ms） | `iw dev wlan0 link` 看 bitrate | 检查是否 2.4G / 信号弱 |
| USB 通道不通 | `ip addr show usb0` | 静态配地址，**不要发 DHCP** |

---

## 7. 教训

1. **改网络配置前，先确认「这份配置在哪里被真正读取」**。
   这台设备有一半的配置在 initramfs 里，改 rootfs 无效。

2. **不要在一个共用网络里发 DHCP**。哪怕只是「测试一下」。
   Windows 会立刻接受租约并改默认路由，影响用户的所有流量。

3. **爆炸半径评估**：这个改动会不会影响「用户正在用的东西」？
   如果会，先隔离（独立网段/临时接口），再动手。

4. **保留一条带外通道**（USB）。WiFi 挂了还能救，
   这是「远程设备」的基本要求。
