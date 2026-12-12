K=/home/charleschan/kernel-src/android_kernel_xiaomi_sm8250-a5b3099017ae581aae8bf597b2f9c8c765026af1
C="$K/out/.config"
show() {
  for s in "$@"; do
    v=$(grep -E "^(CONFIG_${s}=|# CONFIG_${s} is not set)" "$C" | tail -1)
    [ -z "$v" ] && v="(无此行)"
    printf "  %-32s %s\n" "$s" "$v"
  done
}
echo "== IPC 命名空间前置 =="
show SYSVIPC POSIX_MQUEUE
echo "== Docker NAT / 转发所需 =="
show IP_NF_TARGET_MASQUERADE IP_NF_FILTER NETFILTER_XT_MATCH_CONNTRACK \
     NETFILTER_XT_MATCH_ADDRTYPE BRIDGE_NETFILTER NETFILTER_XT_NAT \
     NF_CONNTRACK IP_NF_MANGLE NETFILTER_XT_MATCH_COMMENT
echo "== cgroup / 其它 =="
show BLK_CGROUP CGROUP_NET_CLASSID CGROUP_HUGETLB DEVPTS_MULTIPLE_INSTANCES \
     CGROUP_PERF CGROUP_NET_PRIO MEMCG_SWAP
