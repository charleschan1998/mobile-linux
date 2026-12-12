#!/bin/bash
export HOME=/home/charleschan
echo "=== procs ==="
ps -eo pid,etime,args | grep -E "pmbootstrap|apk.static" | grep -v grep | cut -c1-160
echo
P=$(ps -eo pid,args | grep "pmbootstrap.py -y build" | grep -v grep | awk '{print $1}' | head -1)
echo "pmbootstrap pid=$P"
if [ -n "$P" ]; then
  echo "--- proxy env (pmbootstrap) ---"
  tr '\0' '\n' < /proc/$P/environ 2>/dev/null | grep -iE "proxy" || echo "(none)"
fi
A=$(ps -eo pid,args | grep "apk.static" | grep -v grep | awk '{print $1}' | head -1)
echo "apk pid=$A"
if [ -n "$A" ]; then
  tr '\0' '\n' < /proc/$A/environ 2>/dev/null | grep -iE "proxy|http" || echo "(none)"
  echo "--- net sockets ---"
  ss -tnp 2>/dev/null | grep -E "pid=$A," | head -5
fi
