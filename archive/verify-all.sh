#!/bin/bash
# 一次性跑完整验证链：rootfs 自愈 -> SSH 登录
# 两步放在同一个 shell 里，避免 WSL 实例重启导致 /tmp 里的临时镜像丢失
W=/mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45
echo "########## A. rootfs 自愈 ##########"
bash "$W/test-rootfs.sh"
echo
echo "########## B. SSH 端到端 ##########"
bash "$W/test-ssh2.sh"
echo
echo "########## C. SSH 结果 ##########"
cat /tmp/ssh-test.log 2>/dev/null | tail -22
