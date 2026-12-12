#!/bin/bash
# 严格版：刷完必须等 UFS 写完、且通道确认正常，才允许重启
cd "C:/Users/85254/WorkBuddy/2026-12-09-20-01-45" || exit 1
FB="C:/Users/85254/WorkBuddy/2026-12-09-20-01-45/miflash/miflash_unlock_7.6.727.43/fastboot.exe"
ADB="C:/Users/85254/AppData/Local/Microsoft/WinGet/Packages/Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe/platform-tools/adb.exe"
LOG=wait-write.log
: > "$LOG"
say(){ echo "$(date +%H:%M:%S)  $*" | tee -a "$LOG"; }
die(){ say "!!! 中止: $*"; say "!!! 后续步骤一律不执行"; exit 1; }

# 严格一步：输出必须含 Finished. Total time，且不含 FAILED/error/no link，且非空
step(){
  local name="$1"; shift
  say "===== $name ====="
  local out rc
  out=$(timeout 400 "$FB" "$@" 2>&1 | tr -d '\r')
  rc=$?
  echo "$out" | sed 's/^/    | /' | tee -a "$LOG" >/dev/null
  say "    exit=$rc"
  [ -z "$out" ] && die "$name 输出为空（超时或无响应）"
  echo "$out" | grep -qi "FAILED\|error\|no link\|Invalid" && die "$name 报错"
  echo "$out" | grep -q "Finished. Total time" || die "$name 没有 Finished 标记"
  say "    ✓ $name 明确成功"
  return 0
}

# 通道屏障：连续 3 次 getvar 正常应答，才算 UFS 写完
barrier(){
  local tag="$1" ok=0 i out
  say "===== 通道屏障（$tag）：要求连续 3 次 getvar 正常 ====="
  for i in $(seq 1 20); do
    out=$(timeout 15 "$FB" getvar battery-voltage 2>&1 | tr -d '\r')
    if echo "$out" | grep -q "battery-voltage" && ! echo "$out" | grep -qi "no link\|FAILED"; then
      ok=$((ok+1)); say "    第${i}次: 正常 ($ok/3)"
      [ $ok -ge 3 ] && { say "    ✓ 通道稳定，UFS 已写完"; return 0; }
    else
      ok=0; say "    第${i}次: 无响应/断链，重置计数"
    fi
    sleep 5
  done
  die "通道屏障 $tag 未通过（20 次探测都没拿到连续 3 次正常）"
}

say "########## 开始 ##########"
say "目标：验证「刷完等够再重启」是否才是正确姿势"
say "镜像：原厂 boot（已知可启动，128MB 完整分区转储）+ 原厂 misc + 清 userdata"

# 0 设备
say "===== 0: 设备 ====="
D=$("$FB" devices 2>&1 | tr -d '\r' | awk 'NF{print $1; exit}')
[ -z "$D" ] && die "没有 fastboot 设备"
say "    fastboot: $D"

# 1 原厂 misc（4MB）
step "1/6 刷原厂 misc" flash misc backup/misc.img

# 2 原厂 boot（128MB，这是关键一步）
step "2/6 刷原厂 boot（128MB）" flash boot backup/boot-android-original.img

# 3 等 UFS 写完 —— 这一步是这轮唯一的新增
say "===== 3/6 静置 90 秒，让 ABL 把 128MB 真正写进 UFS ====="
for i in $(seq 1 9); do sleep 10; say "    已等 $((i*10))s"; done
barrier "写 boot 后"

# 4 清 userdata
step "4/6 清 userdata（让 MIUI 重建 f2fs）" erase userdata
say "===== 4b 静置 40 秒 ====="
for i in $(seq 1 4); do sleep 10; say "    已等 $((i*10))s"; done
barrier "清 userdata 后"

# 5 重启
step "5/6 重启" reboot

# 6 观测 300 秒
say "===== 6/6 观测 300 秒（PnP 手机 VID / adb / fastboot）====="
PS="/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
prev=""; hit=0
for i in $(seq 1 60); do
  a=$("$ADB" devices 2>/dev/null | awk 'NR>1&&NF{printf "%s(%s) ",$1,$2}')
  f=$("$FB" devices 2>/dev/null | awk 'NF{printf "%s ",$1}')
  p=$("$PS" -NoProfile -Command "(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | ? { \$_.InstanceId -match 'VID_0525|VID_18D1|VID_2717|VID_05C6' } | % { \$_.InstanceId.Split('\\')[1] }) -join ','" 2>/dev/null | tr -d '\r\n')
  cur="adb=[$a] fb=[$f] pnp=[$p]"
  if [ "$cur" != "$prev" ]; then say "t+$((i*5))s $cur"; prev="$cur"; fi
  [ -n "$p" ] && hit=$((hit+1))
  [ $((i % 12)) -eq 0 ] && say "t+$((i*5))s 心跳（pnp 命中累计 $hit 次）"
  sleep 5
done

say "########## 结束 ##########"
if [ $hit -gt 0 ]; then
  say "结论：设备启动后枚举了 → 硬件正常，「等够再重启」就是根因"
else
  say "结论：300 秒零枚举 → 「异步写盘中打断」假设也被排除"
fi
