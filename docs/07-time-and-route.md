# 时间与路由

这两个问题表面上无关，实际是一根绳上的：**时间错乱让 TLS 全挂，
路由错乱让网络全挂，而它们又互相掩盖**——网络不通时校时必然失败，
校时失败又让你以为是网络问题。所以放在同一篇。

---

## 1. 这台机器没有可用的 RTC

`lmi` 的 RTC 是 PM8150 里的 `rtc-pm8xxx`，**驱动正常注册，但没有备电**
（没有 coin cell，或电池已耗尽）。每次冷启动内核都从 RTC 读到 1970：

```
$ sudo dmesg | grep -i rtc
[    0.881898] rtc-pm8xxx c440000.qcom,spmi:qcom,pm8150@0:qcom,pm8150_rtc:
             rtc core: registered pm8xxx_rtc as rtc0
[    0.881948] rtc-pm8xxx c440000.qcom,spmi:qcom,pm8150@0:qcom,pm8150_rtc:
             setting system clock to 1970-01-04 03:48:29 UTC (272909)
```

**`hwclock -w` 写了也没用**。实测：

```bash
sudo date -s "2026-12-12 23:34:00"   # 内核时间正确
sudo hwclock -w                       # 写进 RTC，返回 0，无报错
sudo hwclock -r
# 1970-01-04 11:48:58  ← 写不进去，硬件不保存
```

不要被 `hwclock -w` 的返回码骗了，也不要以为「写一次就永久解决」。

### 时间错的连锁后果

| 表现 | 原因 |
|------|------|
| `git clone/push` 报 `certificate is not yet valid` | TLS 校验证书有效期，1970 早于签发日 |
| `curl https://...` 全部失败 | 同上 |
| `apt update` 报签名过期 | GPG 签名时间校验 |
| 日志时间戳全是 1970-01-04 | 无法对时序，排查全靠猜 |
| docker 容器内时间错乱 | 继承宿主时钟 |

**唯一出路是联网校时。** 而联网校时又依赖路由正确——见第 3 节。

---

## 2. 校时链路：为什么用 HTTP Date 而不是 NTP

`device/lmi-timesync` 的策略是 **HTTP Date 头优先，NTP 兜底**。

### 为什么 ntpd 不行

NTP 有 panic 阈值（默认 1000 秒）。偏移 56 年时：

```bash
$ sudo ntpd -q -p 223.5.5.5
$ echo $?
0                    ← 返回 0！
$ date +%Y
1970                 ← 但时间根本没变
```

**`ntpd` 在偏移过大时直接放弃 step，但仍然返回退出码 0。**
这是最坑的地方——脚本里 `ntpd ... && echo 成功` 会打印「成功」，
实际上什么都没做。

所以判据必须是**检查年份**，不能看退出码：

```sh
ok() {
    _y=$(date +%Y 2>/dev/null)
    [ -n "$_y" ] && [ "$_y" -ge 2025 ] 2>/dev/null
}
```

### 为什么 HTTP Date 行

`HEAD / HTTP/1.0` 的响应头里有 `Date:`，是**明文传输，不受本地时钟影响**，
也不需要证书校验。拿到就能 `date -s`。

```bash
# 手工验证
python3 -c "
import socket
s = socket.create_connection(('223.5.5.5', 80), 3)
s.sendall(b'HEAD / HTTP/1.0\r\nHost: 223.5.5.5\r\n\r\n')
print(s.recv(2048).decode('latin1'))
" | grep -i '^date:'
# Date: Sat, 12 Dec 2026 15:34:01 GMT
```

注意 `223.5.5.5`（阿里 DNS）的 80 端口会回 HTTP，比 `www.baidu.com` 快且稳，
所以放在首选。

---

## 3. 校时顺序：必须在 WiFi 之后，且不能同步调用

### 原来的错误

`/.lmi-setup.sh` 里校时排在 **QRTR/WiFi 之前**（注释还写着「放在最后」，
与实际完全相反）。执行到那一行时：

- WiFi 还没启动，没有默认路由
- `lmi-timesync` 内部要「等路由 30s + HTTP 重试 6 轮 + NTP 兜底」
- 最坏阻塞 60s 以上，把后面的 QRTR/WiFi 启动全拖住
- 而且**必然失败**——根本没网

### 现在的做法

拆成两步，`device/lmi-timesync-boot` 负责「等网络真的通了再校时」：

```sh
# /.lmi-setup.sh 里只负责扔到后台
if [ -x /usr/local/bin/lmi-timesync-boot ]; then
    setsid /usr/local/bin/lmi-timesync-boot >/dev/null 2>&1 </dev/null &
fi
```

`lmi-timesync-boot` 内部：

1. 已正确（年份 ≥ 2025）→ 直接退出，不折腾
2. 等默认路由，最长 120s
3. 调 `lmi-timesync`
4. 成功则 `hwclock -w`（虽然没备电，但换了有备电的硬件就能生效）

### 实测时序

```
[+5s]  === 开机校时开始，当前 1970-01-04 03:48:34 UTC
[+24s] 默认路由就绪（等待 18s）: default via 192.168.31.1 dev wlan0 metric 310
[+24s] HTTP 校时成功: Sat Dec 12 15:35:37 UTC 2026
[+24s] === 校时成功: 2026-12-12 23:35:37 CST ===
```

**开机 24 秒时间就正确了**，且不阻塞任何其他启动项。
SSH 在 15s 就可用，中间有 9 秒窗口时间还是错的（不影响登录）。

---

## 4. ★ 死路由：WiFi 连上了却没网

这是本项目第二隐蔽的坑（第一是 `fs_ready`）。

### 症状

```bash
$ ip -br addr show wlan0
wlan0  UP  192.168.31.188/24          # 有 IP
$ iw dev wlan0 link
Connected to 8c:de:f9:d5:9e:41        # 已关联
$ sudo ping -c2 192.168.31.1
2 packets received, 0% loss           # 网关通！
$ sudo ping -c2 223.5.5.5
2 packets transmitted, 0 received     # 公网不通
$ curl -I https://github.com
curl: (7) Failed to connect             # 完全没网
```

看门狗的三级判据（接口在 / 已关联 / 有 IP）**全部通过**，认为一切正常。

### 根因

```bash
$ ip route
default via 172.16.42.2 dev usb0 linkdown       # ← 罪魁，metric 0
default via 192.168.31.1 dev wlan0 metric 310
```

`setup.sh` 原来无条件执行：

```sh
ip route replace default via 172.16.42.2 dev usb0   # 没有 metric，默认 0
```

拔掉 USB 后，`usb0` 接口**仍然存在**（RNDIS gadget 一直注册），只是 `DOWN`。
而 `ip route replace` **不会因为接口 down 就拒绝**，照样加得进去。

于是：

- `usb0` 的路由 metric = **0**，`wlan0` 的是 **310**（udhcpc 默认）
- 内核选 metric 小的 → 所有出网流量走 `usb0`
- `usb0` 是 down，包发不出去

**为什么 ping 网关能通**：`192.168.31.1` 命中 `192.168.31.0/24 dev wlan0` 这条
**直连路由**（scope link），根本不经过 `default`。所以「网关通」是个假象。

```bash
$ ip route get 223.5.5.5
223.5.5.5 via 172.16.42.2 dev usb0 src 172.16.42.1   # 一眼看出走错
```

### 三层修复

**① `setup.sh` 加 carrier 判断**（不能只看接口是否存在）：

```sh
if [ -e /sys/class/net/usb0 ] && [ "$(cat /sys/class/net/usb0/carrier 2>/dev/null)" = "1" ]; then
    ip route replace default via 172.16.42.2 dev usb0 metric 100
else
    echo "[s] usb0 无链路，跳过 USB 默认路由"
fi
```

用 `metric 100`：插着 USB 时优先走有线（更快更稳），拔掉后自动回落 wlan0。

**② 开机清理残留**（上一次运行留下的死路由）：

```sh
for _dev in $(ip route show default | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}' | sort -u); do
    if [ "$(cat "/sys/class/net/$_dev/operstate" 2>/dev/null)" = "down" ]; then
        ip route del default dev "$_dev"
    fi
done
```

**③ 看门狗每轮清理**（覆盖「开机插着、之后拔线」的动态场景）：

`lmi-wifi-watchdog` 每 20s 巡检时调用 `clean_dead_default()`。

**关键点：必须无条件每轮执行，不能放进故障分支。**
因为 WiFi 本身状态正常时，看门狗会走「一切正常」分支，
根本发现不了「有 IP 但出不了网」。

### 实测验证

```bash
# 人为造一条死路由
$ sudo ip route add default via 172.16.42.2 dev usb0 metric 100
$ ip route | grep ^default
default via 172.16.42.2 dev usb0 metric 100 linkdown
default via 192.168.31.1 dev wlan0 metric 310

# 等一个巡检周期（INTERVAL=5 测试）
$ tail -1 /var/log/lmi-wifi-watchdog.log
[2026-12-12 23:34:54] ROUTE: 删除死路由 default dev usb0 (operstate=down)

$ ip route | grep ^default
default via 192.168.31.1 dev wlan0 metric 310    # 只剩正确的
```

---

## 5. 排查速查

```bash
# 时间
date "+%F %T %Z"
sudo hwclock -r                                  # 无备电时永远是 1970，别慌
sudo cat /var/log/lmi-timesync-boot.log          # 校时过程（用 uptime 索引）
sudo dmesg | grep -i "setting system clock"      # 开机时 RTC 给了什么

# 路由
ip route | grep ^default                         # 看有没有 linkdown 的
ip route get 223.5.5.5                           # 一眼看出实际走哪个口
sudo cat /var/log/lmi-setup.log | grep -E "usb0|路由"
sudo grep ROUTE /var/log/lmi-wifi-watchdog.log   # 死路由被清理的记录

# 分层定位「到底哪一层断了」
sudo ping -c2 192.168.31.1        # ① 二层/三层到网关
ip route get 223.5.5.5            # ② 路由选对了吗（这一步最容易被跳过）
sudo ping -c2 223.5.5.5           # ③ 出网
nslookup github.com               # ④ DNS
```

**排查铁律：`ping 网关通` 不能证明网络正常。** 同网段走直连路由，
与 `default` 完全无关。必须看 `ip route get <公网IP>`。
