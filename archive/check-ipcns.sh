K=/home/charleschan/kernel-src/android_kernel_xiaomi_sm8250-a5b3099017ae581aae8bf597b2f9c8c765026af1
echo "== init/Kconfig 1140-1180 =="
sed -n '1140,1180p' "$K/init/Kconfig"
echo "== SYSVIPC 现状 =="
grep -E '^(CONFIG_SYSVIPC|# CONFIG_SYSVIPC)' "$K/out/.config" || echo "(无 SYSVIPC 行)"
echo "== 其它相关 =="
grep -E '^(CONFIG_POSIX_MQUEUE|# CONFIG_POSIX_MQUEUE|CONFIG_CGROUP_BPF|CONFIG_KEYS|CONFIG_IPV6|CONFIG_MEMCG_SWAP|CONFIG_MEMCG_KMEM)' "$K/out/.config" | head -10
