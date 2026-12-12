#!/bin/bash
cd /mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45/.verify || exit 1
for f in init-probe.sh; do
  if dash -n "$f" 2>e1.txt; then echo "  OK   $f (dash)"; else echo "  FAIL $f (dash)"; cat e1.txt; fi
  if busybox ash -n "$f" 2>e2.txt; then echo "  OK   $f (ash)"; else echo "  FAIL $f (ash)"; cat e2.txt; fi
done
