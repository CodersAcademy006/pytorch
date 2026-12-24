#!/usr/bin/env bash
set -x
echo "--- /proc/cpuinfo (processor 0 block)"
awk 'BEGIN{RS="";} NR==1' /proc/cpuinfo
echo "--- count of lines mentioning cache in /proc/cpuinfo"
grep -i -c cache /proc/cpuinfo || true
echo "--- topology files cpu0"
for f in /sys/devices/system/cpu/cpu0/topology/*; do echo "$f: $(cat $f 2>&1 | head -1)"; done
echo "--- sysfs cpu0 dir"
ls /sys/devices/system/cpu/cpu0
echo "--- devicetree cpus"
ls /sys/firmware/devicetree/base/cpus 2>&1 | head
for f in /sys/firmware/devicetree/base/cpus/cpu@0/*; do
  n=$(basename "$f")
  case $n in
    d-cache*|i-cache*|next-level-cache|riscv,isa|mmu-type|compatible) echo "$n: $(tr -d '\0' < "$f" | head -c 120)";;
  esac
done 2>&1 | head -20
echo "=== cpuinfo experiment: tolerate leading '-' in uint32 parse"
git clone --quiet https://github.com/pytorch/cpuinfo /tmp/cpuinfo
cd /tmp/cpuinfo
git checkout --quiet 58610d0f392752dae1547ece759d4a2254cffbad
grep -n "uint32_parser" src/linux/processors.c | head
python3 - <<'P'
p='src/linux/processors.c'
s=open(p).read()
s=s.replace('static bool uint32_parser(','static bool uint32_parser_orig(',1)
shim='''
static bool uint32_parser(const char* filename, const char* text_start, const char* text_end, void* context, uint32_t line) {
	if (text_start < text_end && *text_start == '-') { *((uint32_t*)context) = 0; return true; }
	return uint32_parser_orig(filename, text_start, text_end, context, line);
}
'''
i=s.index('uint32_parser_orig'); j=s.index('\n}\n',i)+3
s=s[:j]+shim+s[j:]
open(p,'w').write(s)
P
grep -n "uint32_parser" src/linux/processors.c | head
cmake -S . -B /tmp/bx -DCMAKE_BUILD_TYPE=Release -DCPUINFO_BUILD_UNIT_TESTS=OFF -DCPUINFO_BUILD_MOCK_TESTS=OFF -DCPUINFO_BUILD_BENCHMARKS=OFF -DCPUINFO_BUILD_TOOLS=ON > /tmp/cm.log 2>&1 || { tail -20 /tmp/cm.log; exit 0; }
cmake --build /tmp/bx -j4 > /tmp/bd.log 2>&1 || { tail -30 /tmp/bd.log; exit 0; }
for t in cpu-info cache-info isa-info; do echo "--- $t"; /tmp/bx/$t 2>&1 | head -40; done
