#!/bin/bash
export HOME=/home/charleschan
cd /home/charleschan/pmbootstrap || exit 1
./pmbootstrap.py build --help 2>&1 | head -40
echo "=== install --help (image opt) ==="
./pmbootstrap.py install --help 2>&1 | sed -n '1,40p'
