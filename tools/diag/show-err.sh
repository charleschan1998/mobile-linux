#!/bin/bash
export HOME=/home/charleschan
L=/home/charleschan/.local/var/pmbootstrap/log.txt
N=$(grep -n "cross compiling: crossdirect" "$L" | tail -1 | cut -d: -f1)
echo "start line=$N"
sed -n "${N},$((N+34))p" "$L" | cut -c1-260
