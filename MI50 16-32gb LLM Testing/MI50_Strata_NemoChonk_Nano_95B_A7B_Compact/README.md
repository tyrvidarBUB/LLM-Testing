# NemoChonk-Nano-95B-A7B-Compact on one Instinct MI50 32 GB — Strata `ncx` engine, gfx906 optimization

The first working, optimized run of Strata's `ncx` engine (the `strata-nemochonk` binary) on gfx906.
Strata classifies gfx906 (MI50/MI60, wave64-only) as `ArchClass::UNKNOWN` and sends prefill to slow
portable paths; this work makes it run and makes it fast — **prefill 82.7 → 423.5 tok/s (5.12×)**, decode
unchanged — entirely opt-in, with the default path byte-identical to the preserved baseline. Everything
below was measured on the card it describes; the code changes are a 5-file patch against Strata `715c2c3`
(see [`build/`](build/) and the `gfx906-ncx-optimizations` branch on `tyrvidarBUB/Strata`).

| | |
|---|---|
| Card | AMD Instinct MI50 32 GB, **gfx906** (wave64-only), 60 CUs, HIP device 0 |
| CPU / RAM | Xeon E5-2697 v4 (18 c / 36 t, **AVX2, no AVX-512**); 79 GiB available, **30.72 GiB pinned for expert RAM-parking** |
| Engine | Strata **0.2.40** / `ncx`, upstream `Niko1221/Strata` @ `715c2c3` + branch `gfx906-ncx-optimizations` (`ef32384`, 5 files, +40/−12) |
| Toolchain | ROCm **10.0** (TheRock gfx906 build, `~/ai/rocm-gfx906/.../core-10.0`); `ninja ncx`; no `HSA_OVERRIDE_GFX_VERSION` |
| Model | `NemoChonk-Nano-95B-A7B-Compact.strata`, **35.53 GiB**, SHA-256 `27d47907…60812` (verified), `.strata v3.1`, 805 tensors, **28 MoE layers, 512 experts/layer** (14,336 slabs), 95B total / 7B active |
| Memory plan | `expert_mode: pool` + RAM parking: trunk 4.33 GiB + experts 24.42 GiB (pool) + state 0.34 GiB; **VRAM ~30.2 / 32 GiB (94 %)** stable, no drift/OOM; 16 AVX2 threads compute expert misses in place |
| Run env | `ROCR_VISIBLE_DEVICES=0`, `LD_LIBRARY_PATH=$ROCM/lib:$ROCM/lib64`; model load ~17 s cold |
| Dates | baseline + Phase 2 + MTP 2026-12-22; Option 3 confirmation 2026-12-23 |

*Power draw and junction/HBM thermals were **not** captured for these runs (the GPU-util samples are
`NA`); only VRAM was sampled. This is an engine-optimization benchmark, not a thermal/power run.*

## The problem

gfx906 has no class in `ncx_arch.hpp`, so it gets `wmma_gemm=false` and falls to portable slow paths:
dequant-int8 → bf16-workspace prefill GEMM (gfx906 has **no native BF16** and **no WMMA**), and FMA decode
GEMV. Baseline prefill is **flat 4K→16K (~82.6 tok/s)** — compute-bound on the trunk GEMM, not attention
scaling. The enabler for everything below is a pre-existing `hip_compat` shim that gives a **logical
wave32 on physical wave64**, so Strata's RDNA2 wave32 kernels run unmodified on gfx906.

## Results

| stage | enable | 4K prefill | 16K prefill | decode | vs baseline |
|---|---|---|---|---|---|
| baseline (preserved) | — | 82.7 | 82.6 | 35.4 | 1× |
| + step 1: fdot2 trunk GEMM | `NCX_WMMA_GEMM=1` | 91.1 | — | 35.4 | 1.10× |
| + step 2: grouped experts | `NCX_WMMA_GEMM=1 NCX_GROUPED=1` | **352.9** | — | 35.4 | **4.27×** |
| + Option 3: strided GDP scan | `… NCX_GDP_SCAN=1` | **423.5** | **426.5** | 35.6 | **5.12×** |

Decode is unchanged throughout (all three levers are prefill-only). Cumulative **5.12× prefill**; at 16K,
82.6 → 426.5 = **5.16×**.

### Step 1 — fdot2 trunk GEMM (`NCX_WMMA_GEMM=1`, +10.1 %)

Route the M>8 prefill GEMM to the RDNA2 (gfx103x) fdot2 trunk kernel `k_gemm_fdot2_64_r2`, which is
**wave-size agnostic** (indexes by `threadIdx.x`, only `__syncthreads()`, no shuffles) so it runs unchanged
on gfx906 wave64. gfx906 has real `v_dot2_f32_f16` (fdot2). Only +10 % because the trunk GEMM is just
~15–18 % of baseline prefill.

### Step 2 — grouped experts (`NCX_GROUPED=1`, the big lever, 4.27×)

Routed experts dominate prefill, and gfx906's default `ArchConfig` left them on the slow float path. Reuse
the RDNA2 fdot2 **grouped-expert** kernels `k_expert_w1_r2`/`k_expert_w2_r2` (they assume wave32 +
`warp_fwht128`, which the shim makes wave64-safe). Grouped needs `T ≥ 32`. **Prefill 82.7 → 352.9 = 4.27×.**
Grouped-only (bf16 trunk) is 255.4; the step-1 trunk fdot2 adds ~38 % on top.

**sdot4 grouped variant — tested and rejected on gfx906.** `NCX_R2_SDOT4=1` selects the 4-MACs/inst
`v_dot4_i32_i8` kernels (2× the fdot2 MAC rate, a win on RDNA2). On gfx906 it is a **loss**: slower
(330 vs ~352 tok/s) and more lossy (0/48 token match vs the float path). **Do not assume sdot4 wins on
Vega** — measure it. Kernels stay compiled but only behind the explicit opt-in.

### Option 3 — the next lever is the GDP scan, not attention (`NCX_GDP_SCAN=1`, +19.8 %)

A per-phase profile (`NCX_PROF=1` on the `bench` command) of the step-2 candidate shows where 4K prefill
time actually goes:

| phase | ms/tok | % |
|---|---|---|
| expert GEMMs (`x_w1`+`x_w2`) | 1.211 | 42.7 % (already grouped-fdot2) |
| **GDP fused prefill (`g_fast_pp`)** | 0.733 | **25.8 %** |
| DSA (softmax) attention | 0.225 | ~8 % |
| router / norms / rest | ~0.67 | ~23 % |

So the "attention is the bottleneck" guess is wrong by ~3×. The biggest *unoptimized* phase is the GDP
(gated-delta linear-attention) fused prefill; its fast WY-chunked and tensor-core scans are CUDA `sm_80+`
gated, so gfx906 falls to the portable Gram-coupled `k_gdp_scan_prompt`. The fix is an **existing upstream
opt-in switch, not new code**: `NCX_GDP_SCAN=1` selects `k_gdp_scan_strided` — a zero-SMEM,
zero-`__syncthreads()` direct fp32 recurrence that is not CUDA-gated and beats the warp-specialized
128-thread/SMEM prompt scan on wave64. **Prefill 352 → 423.5 tok/s (ABBA avg +19.8 %)**, `g_fast_pp`
0.733 → 0.199 ms/tok (3.7×). Holds at scale: **16K 352.5 → 426.5 (+21 %)**, both flat 4K→16K.

## ABBA (A-B-B-A, decode + prefill reported)

Step 2 (A = preserved baseline, B = `NCX_WMMA_GEMM=1 NCX_GROUPED=1`; `bench/phase2-step2-grouped/`):

| metric | A1 | B1 | B2 | A2 | avg A | avg B | Δ |
|---|---|---|---|---|---|---|---|
| decode (1024 tok) | 35.47 | 35.56 | 35.56 | 35.44 | 35.46 | 35.56 | +0.3 % (noise) |
| prefill 4K | 82.7 | 352.9 | 352.9 | 82.7 | 82.7 | **352.9** | **+326.7 % (4.27×)** |

Option 3 (A = scan0, B = `NCX_GDP_SCAN=1`, same candidate binary; `bench/option3-strided-scan/`):

| metric | A1 | B1 | B2 | A2 | avg A | avg B | Δ |
|---|---|---|---|---|---|---|---|
| decode (1024 tok) | 35.57 | 35.55 | 35.56 | 35.56 | 35.57 | 35.56 | −0.03 % (noise) |
| prefill 4K | 353.3 | 434.8 | 412.2 | 353.6 | 353.5 | **423.5** | **+19.8 %** |

Both Option-3 B runs beat both A runs; the sequential T-loop is ~5 % more run-sensitive than the chunked
scan, but the win is robust at +17…+23 %.

## Parity

The fdot2/grouped/strided paths are FP16-input/FP32-accum (or different float order) vs the emulated-bf16
default, so argmax can flip on near-ties — **coherence-preserving, not bit-identical for every prompt**:

- Step 1 (fdot2 trunk): capitals prompt 64/64 greedy match.
- Step 2 (grouped): **48/48** vs the float path.
- Option 3 (strided scan): greedy **256/256** (4 prompts × gen 64, identical env, only `NCX_GDP_SCAN`
  differs); logit-level `golden` (teacher-forced 4K corpus, 4096 positions) top-1 **4095/4096 (99.98 %)**,
  top-16 overlap 95.6 %, mean |Δlogit| 0.09 — one near-tie position flips. Same math in different float
  order, so rounding-level only.

The **default path (no env flags) is byte-identical to the preserved baseline** (verified: candidate-no-flag
== baseline tokens). All levers are opt-in.

## MTP drafter (DMTP-5) — re-tested, still not a win on gfx906

Speculative decode with the DMTP-5 drafter was ×0.95 pre-optimization (verify M>1 fell to the slow bf16
path). Re-tested after the GEMM work: **still a loss, ×0.96**. The M=1..8 verify-window costs are
byte-identical to baseline (28.33/84.85/244.18 ms vs 28.28/84.83/244.32 for T1/T2/T8; tau 1.04), because
fdot2 accelerates the large-batch prefill GEMM and grouped needs T≥32 — but MTP verify forwards only a
handful of tokens per cycle (small-M range neither covers). **Spec/MTP decode is not worth it on gfx906**
unless a small-M path is optimized. (`bench/mtp-retest/`.)

## Method (per repo rules)

New features **opt-in** via env; **default path byte-identical** to the preserved baseline. **ABBA**
(A-B-B-A) with decode + prefill reported to cancel thermal drift. **Greedy parity** = token-prefix match +
coherence read, plus logit-level `golden` for the scan. **Build every touched backend** (`ninja ncx`);
`nc_unit_test` re-run → ALL PASS (62 checks). No `HSA_OVERRIDE_GFX_VERSION`; logical wave32 preserved on
physical wave64. Profile per phase (`NCX_PROF=1`) before assuming where prefill time goes.

## What is here

```
bench/
  README.md                          index of the runs
  baseline/                          preserved-baseline run: prefill 4K/16K, decode 1024, VRAM samples,
                                     original MTP (×0.95) analysis, build logs
  phase2-step1-fdot2/                step-1 ABBA (82.7→91.1) + greedy parity logs
  phase2-step2-grouped/              step-2 ABBA (82.7→352.9), grouped prefill, sdot4 rejection logs
  option3-strided-scan/              per-phase profile, strided ABBA, scan_parity/ (256/256),
                                     golden_scan0|1/ (logit parity dumps), 16K A/B
  mtp-retest/                        MTP retest (×0.96)
bin/
  strata-nemochonk-baseline          preserved baseline binary (md5 ce462ae2…)
  strata-nemochonk-candidate         step-1+2 candidate binary (md5 e9a9a0aa…); Option 3 is the same
                                     binary + NCX_GDP_SCAN=1
build/
  README.md                          build recipe (toolchain, cmake/ninja, env)
  gfx906-ncx-optimizations.patch     the 5-file patch against Strata 715c2c3
  build-*.log, unit_test.log         build + nc_unit_test logs
```

## Reproduce

Build recipe and the exact patch are in [`build/`](build/). In short: ROCm 10.0 (TheRock gfx906), apply
`gfx906-ncx-optimizations.patch` to Strata `715c2c3`, `ninja ncx`, then run with
`NCX_WMMA_GEMM=1 NCX_GROUPED=1 NCX_GDP_SCAN=1` (all opt-in; drop any to measure that stage). The same
branch is on `tyrvidarBUB/Strata` as `gfx906-ncx-optimizations`.

## Caveats / what this run does not settle

- No power/thermal data (GPU-util samples `NA`); only VRAM was sampled.
- Prefill was measured on a synthetic 4K/16K corpus prompt and a few short prompts; decode on a short
  prompt at gen 1024. Not a serving-protocol run (no TTFT/concurrency/multi-client).
- The strided-scan win is +17…+23 % (B spread 434.8/412.2); the sequential T-loop is more run-sensitive
  than the chunked scan.
- Parity is coherence-preserving, not bit-identical on every near-tie (see Parity above).
- gfx906 has no tensor cores, so the GDP tensor-core scan is not reusable here; the strided scan is the
  portable win.