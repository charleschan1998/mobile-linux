#!/bin/sh
# lmi-wifi-try.sh — 一次性验证 QCA6391 WiFi 起链
# 顺序：openrc softlevel → firmware-mount → 固件实体化 → qrtr-ns → fs_ready → 观察
set -u

FW_SRC=/mnt/vendor/firmware_mnt/image/qca6390
FW_DST=/lib/firmware/qca6390
P=/sys/bus/platform/devices/b0000000.qcom,cnss-qca6390

echo "=========== 1. openrc 环境 ==========="
mkdir -p /run/openrc
touch /run/openrc/softlevel

echo "=========== 2. 挂载 modem 并取固件 ==========="
rc-service lmi-firmware-mount start 2>&1 | tail -3
if [ ! -d "$FW_SRC" ]; then
  echo "!!! $FW_SRC 不存在，挂载失败"
  exit 1
fi

echo "=========== 3. 固件实体化（不用 symlink）==========="
rm -rf "$FW_DST"
mkdir -p "$FW_DST"
cp -L "$FW_SRC"/* "$FW_DST"/ 2>/dev/null
echo "文件数=$(ls "$FW_DST" | wc -l)  软链=$(ls -l "$FW_DST" | grep -c '^l')"
ls -l "$FW_DST/amss20.bin" "$FW_DST/m3.bin" "$FW_DST/bdwlan.bin" 2>/dev/null
# 板数据（部分驱动找 bd_j11.elf）
[ -f "$FW_SRC/bd_j11.elf" ] && cp -L "$FW_SRC/bd_j11.elf" /lib/firmware/ 2>/dev/null

echo "=========== 4. WLAN 配置文件 ==========="
CFG=/lib/firmware/wlan/qca_cld/WCNSS_qcom_cfg.ini
mkdir -p /lib/firmware/wlan/qca_cld
if [ ! -s "$CFG" ]; then
  echo "!!! 缺少 $CFG（需从 vendor 提取）"
else
  echo "已存在: $(wc -l < "$CFG") 行"
  mkdir -p /lib/firmware/wlan/qca_cld/qca6390
  cp "$CFG" /lib/firmware/wlan/qca_cld/qca6390/WCNSS_qcom_cfg.ini
fi

echo "=========== 5. 关键：告诉内核去哪找固件 ==========="
# 本机从未 switch_root，内核的 / 是 initramfs（PID 1 的 root）
# 必须指到 /newroot/lib/firmware（sda34 挂载点），否则内核读不到固件
echo /newroot/lib/firmware > /sys/module/firmware_class/parameters/path
echo "firmware_class.path = $(cat /sys/module/firmware_class/parameters/path)"
echo "内核视角校验:"
ls -l /proc/1/root/newroot/lib/firmware/qca6390/amss20.bin 2>&1

echo "=========== 6. qrtr 名字服务 ==========="
rc-service lmi-qrtr-ns start 2>&1 | tail -2

echo "=========== 6.5 启动固件喂食器（本内核 FALLBACK=y，必须喂）==========="
mkdir -p /var/log
pkill -f lmi-fw-feeder 2>/dev/null
setsid /usr/local/bin/lmi-fw-feeder >/dev/null 2>&1 &
sleep 1
echo "feeder 进程数: $(ps | grep -c '[l]mi-fw-feeder')"

echo "=========== 7. 触发 fs_ready（关键开关）==========="
dmesg -C
echo 1 > "$P/fs_ready"
echo "已写入 fs_ready，等待 20 秒"
sleep 20

echo "=========== 8. 结果 ==========="
echo "--- WLAN 关键日志 ---"
dmesg | grep -iE "cnss|mhi|wlan|firmware download|FW ready|qca" | head -40
echo "--- MHI 状态 ---"
for m in /sys/bus/mhi/devices/*/; do
  [ -d "$m" ] && echo "  $(basename "$m"): $(cat "$m/state" 2>/dev/null)"
done
echo "--- 网络接口 ---"
ls /sys/class/net | tr '\n' ' '; echo
echo "--- 射频开关 ---"
for r in /sys/class/rfkill/*/; do
  [ -d "$r" ] && echo "  $(basename "$r"): $(cat "$r/name" 2>/dev/null) soft=$(cat "$r/soft" 2>/dev/null)"
done
echo "=========== 完成 ==========="
