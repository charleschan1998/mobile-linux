#!/usr/bin/env python3
import re, io, sys, os
p = "/home/charleschan/.local/var/pmbootstrap/cache_git/pmaports/device/downstream/device-xiaomi-lmi/APKBUILD"
s = open(p, encoding="utf-8").read()

orig = s
# 1) drop pd-mapper deps
s = s.replace("\tpd-mapper\n\tpd-mapper-openrc\n", "")
# 2) guard the runlevel symlink
old_link = '\tln -s /etc/init.d/pd-mapper "$pkgdir"/etc/runlevels/default/pd-mapper\n'
new_link = ('\tif [ -e "$pkgdir"/etc/init.d/pd-mapper ]; then ln -s /etc/init.d/pd-mapper '
            '"$pkgdir"/etc/runlevels/default/pd-mapper; fi\n')
s = s.replace(old_link, new_link)
# 3) bump pkgrel
s = re.sub(r"^pkgrel=145$", "pkgrel=146", s, flags=re.M)

if s == orig:
    print("NO CHANGE!")
    sys.exit(1)

open(p, "w", encoding="utf-8").write(s)
print("patched OK")
print("pd-mapper deps left:", s.count("\tpd-mapper"))
print("pkgrel line:", [l for l in s.splitlines() if l.startswith("pkgrel")])
