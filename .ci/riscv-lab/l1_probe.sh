#!/usr/bin/env bash
# Prints every place a cache size could come from on a riscv64 Linux box.
echo "== kernel/isa"; uname -r; grep -m1 '^isa' /proc/cpuinfo
echo "== sysfs cache dir"; ls /sys/devices/system/cpu/cpu0/cache 2>&1 | head -3
echo "== getconf"; getconf LEVEL1_DCACHE_SIZE; getconf LEVEL2_CACHE_SIZE
echo "== topology ids"; for f in core_id die_id physical_package_id; do echo "$f: $(cat /sys/devices/system/cpu/cpu0/topology/$f 2>&1)"; done
echo "== /proc/cpuinfo cache fields"; grep -i -m6 'cache' /proc/cpuinfo
echo "== torch capabilities (if installed)"
python3 - <<'P' 2>&1
try:
    import torch
    c = torch.cpu.get_capabilities()
    print({k: c.get(k) for k in ("l1d_cache_size", "l2_cache_size", "num_logical_cores")})
except Exception as e:
    print("torch not available:", e)
P
