#!/usr/bin/env bash
# Lab 3 on RISE riscv64 runner. Each section is independent; failures do not stop the next one.
SEC() { echo; echo "############ $*"; }
SEC "A. l1 probe script"; bash .ci/riscv-lab/l1_probe.sh 2>&1 | head -40

SEC "B. cpuinfo with leading '-' tolerated (experiment only)"
( set -x
  git clone --quiet https://github.com/pytorch/cpuinfo /tmp/cpuinfo && cd /tmp/cpuinfo &&
  git checkout --quiet 58610d0f392752dae1547ece759d4a2254cffbad &&
  python3 - <<'P'
p='src/linux/processors.c'
s=open(p).read()
s=s.replace('static bool uint32_parser(','static bool uint32_parser_orig(',1)
shim='''
static bool uint32_parser(const char* filename, const char* text_start, const char* text_end, void* context) {
	if (text_start < text_end && *text_start == '-') { *((uint32_t*)context) = 0; return true; }
	return uint32_parser_orig(filename, text_start, text_end, context);
}
'''
i=s.index('uint32_parser_orig'); j=s.index('\n}\n',i)+3
open(p,'w').write(s[:j]+shim+s[j:])
P
  cmake -S . -B /tmp/bx -DCMAKE_BUILD_TYPE=Release -DCPUINFO_BUILD_UNIT_TESTS=OFF -DCPUINFO_BUILD_MOCK_TESTS=OFF -DCPUINFO_BUILD_BENCHMARKS=OFF -DCPUINFO_BUILD_TOOLS=ON > /tmp/cm.log 2>&1 || tail -15 /tmp/cm.log
  cmake --build /tmp/bx -j4 > /tmp/bd.log 2>&1 || tail -25 /tmp/bd.log
  for t in cpu-info cache-info isa-info; do echo "--- $t"; /tmp/bx/$t 2>&1 | head -40; done
) 2>&1 | grep -v "^+ " | head -120

SEC "C. install torch from RISE index"
python3 -m venv /tmp/v && . /tmp/v/bin/activate
pip install --quiet --upgrade pip
pip install --quiet --prefer-binary --extra-index-url https://pypi.riseproject.dev/simple/ torch numpy pytest 2>&1 | tail -3
python - <<'P'
import torch
print("torch", torch.__version__, torch.version.git_version)
print("supported quantized engines:", torch.backends.quantized.supported_engines)
P
SHA=$(python -c "import torch;print(torch.version.git_version)")

SEC "D. matrix_exp non-finite (tests from pytorch#207223, unpatched wheel)"
python - <<'P' 2>&1 | head -60
import math, itertools, torch
bad = ok = 0; examples = []
for dtype in (torch.float, torch.double, torch.complex64, torch.complex128):
    for value in (float("nan"), float("inf"), -float("inf")):
        for idx in (0, 1, 3):
            diag = torch.tensor([1, 4, 16, 0], dtype=dtype).unsqueeze(-1).expand(-1, 2)
            x = torch.diag_embed(diag); expected = torch.diag_embed(diag.exp())
            x[idx, 0, 0] = value
            try:
                a = torch.linalg.matrix_exp(x)
                fin = [i for i in range(4) if i != idx]
                same = torch.allclose(a[fin], expected[fin], equal_nan=True)
                aff = a[idx]
                flag_ok = aff.isnan().all().item() if math.isnan(value) else (not aff.isfinite().all().item())
                if same and flag_ok: ok += 1
                else:
                    bad += 1; examples.append((str(dtype), value, idx, "others_ok" if same else "OTHER MATRICES CHANGED", "affected_ok" if flag_ok else "affected wrong"))
            except Exception as e:
                bad += 1; examples.append((str(dtype), value, idx, "EXC", repr(e)[:80]))
print("matrix_exp 2x2 nonfinite cases: ok", ok, "bad", bad)
for e in examples[:12]: print(" ", e)
P

SEC "E. Inductor CPP GEMM autotune assert, native"
timeout 600 python - <<'P' 2>&1 | tail -25
import torch, torch._inductor.config as c
c.max_autotune = True; c.max_autotune_gemm_backends = "CPP,ATEN"; c.cpp.weight_prepack = True
m = torch.nn.Linear(64, 64).eval()
x = torch.randn(8, 64)
try:
    with torch.no_grad():
        y = torch.compile(m)(x)
    print("compiled and ran ok", y.shape)
except Exception as e:
    s = repr(e)
    print("EXC:", s[:600])
    print("L1 assert present:", "L1_cache_size" in s)
P

SEC "F. linear_cross_entropy ULP measurement (test_nn.py at wheel sha $SHA)"
mkdir -p /tmp/t && cd /tmp/t && git init -q . && git remote add o https://github.com/pytorch/pytorch &&
  git sparse-checkout init --cone && git sparse-checkout set test && git fetch -q --depth 1 o "$SHA" && git checkout -q FETCH_HEAD && echo "test dir at $(git rev-parse --short HEAD)"
cd /tmp/t/test
python3 - <<'P'
p='test_nn.py'; s=open(p).read()
anchor='        self.assertLessEqual(maximal_input_grad_err, input_grad_err_tol,'
assert anchor in s
add='        print("ULPMEASURE", self.id().split(".")[-1], "out", maximal_output_max_ulp_diff, "in_grad", maximal_input_grad_max_ulp_diff, "w_grad", maximal_linear_weight_grad_max_ulp_diff, flush=True)\n'
open(p,'w').write(s.replace(anchor, add+anchor, 1))
P
timeout 1500 python test_nn.py -k "test_linear_cross_entropy_loss_prob_target and float32" 2>&1 | grep -E "ULPMEASURE|^Ran |^FAILED|^OK|AssertionError: [0-9]+ not less" | sort | uniq | head -80
echo "--- ULP summary"; echo "(see ULPMEASURE lines above; max in_grad is what #209343 cares about, cap 384)"
