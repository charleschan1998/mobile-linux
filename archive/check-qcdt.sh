#!/bin/bash
python3 - <<'PY'
paths = {
 "stock": "/mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45/backup/boot-android-original.img",
 "ours" : "/mnt/c/Users/85254/WorkBuddy/2026-12-09-20-01-45/images/boot-android.img",
}
for name, p in paths.items():
    d = open(p,'rb').read()
    print("="*60); print(name, p.split('/')[-1], len(d))
    for magic, label in [(b'QCDT','QCDT table'), (b'\xd0\x0d\xfe\xed','FDT'),
                         (b'QCDT\x00','QCDT0'), (b'PMOS', 'PMOS')]:
        idxs=[]; s=0
        while True:
            i=d.find(magic, s)
            if i<0: break
            idxs.append(i); s=i+1
            if len(idxs)>6: break
        print(f"  {label:10s} {magic!r}: {idxs}")
    # 看 ramdisk 之后第一个页的内容前 32 字节
    import struct
    v=struct.unpack_from('<8s9I', d, 0)
    ksize, kaddr, rsize, raddr, ssize, saddr, taddr, page, hdrv = v[1:]
    start = page + ((ksize+page-1)//page)*page + ((rsize+page-1)//page)*page
    print("  after-ramdisk offset:", start)
    print("  head bytes:", d[start:start+48].hex(' '))
PY
