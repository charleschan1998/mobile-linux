#!/bin/sh
# lmi-fw-feeder.sh — 给 CONFIG_FW_LOADER_USER_HELPER_FALLBACK=y 的内核喂固件
#
# 背景：该内核配置下 request_firmware() 不读文件系统，直接走 sysfs fallback，
#       等用户态程序写 /sys/class/firmware/<name>/loading 和 data。
#       pmOS 没有 udev，所以必须自己喂，否则 10 秒后超时。
#
# 协议（kernel firmware_class）：
#   echo 1 > loading   → 声明开始传输
#   cat fw > data      → 写入固件内容
#   echo 0 > loading   → 声明传输完成
#
# 目录名里 '/' 被替换为 '!'，例如 qca6390/amss20.bin → qca6390!amss20.bin

FWROOT=/lib/firmware
LOG=/var/log/lmi-fw-feeder.log
POLL_MS=200

log() { echo "[$(date '+%H:%M:%S')] $*" >> "$LOG"; }

log "feeder 启动，固件根=$FWROOT"

HANDLED=""
while :; do
  for d in /sys/class/firmware/*; do
    [ -d "$d" ] || continue
    [ -w "$d/loading" ] || continue

    n=$(basename "$d")
    case " $HANDLED " in *" $n "*) continue ;; esac

    # 名字里的 ! 还原成 / 找实际文件
    rel=$(printf '%s' "$n" | tr '!' '/')
    f="$FWROOT/$rel"

    if [ ! -f "$f" ]; then
      # 找不到文件就跳过（不要占住 handled，等下次再试）
      continue
    fi

    sz=$(wc -c < "$f" 2>/dev/null)
    if echo 1 > "$d/loading" 2>/dev/null; then
      if cat "$f" > "$d/data" 2>/dev/null; then
        echo 0 > "$d/loading" 2>/dev/null
        log "已喂: $rel ($sz 字节)"
        HANDLED="$HANDLED $n"
      else
        log "写 data 失败: $rel"
        echo 0 > "$d/loading" 2>/dev/null
        HANDLED="$HANDLED $n"
      fi
    else
      # loading 被别的进程占用或已结束，稍后重试
      :
    fi
  done
  # 200ms 轮询（busybox sleep 支持小数）
  sleep 0.2 2>/dev/null || sleep 1
done
