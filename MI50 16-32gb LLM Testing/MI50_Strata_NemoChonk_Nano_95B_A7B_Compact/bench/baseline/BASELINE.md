# Baseline Performance — Unmodified Build (Reference)

Captured 2026-12-22. Hardware: 1× MI50 32GB (gfx906), Xeon E5-2697 v4 (AVX2), ROCm 10.0 (TheRock gfx906 build).
Model: `NemoChonk-Nano-95B-A7B-Compact.strata` (35.53 GiB, SHA256 `27d47907…60812` verified).
Binary: `baseline/bin/strata-nemochonk` (preserved copy of build-gfx906 output; CMakeCache + logs in `baseline/`).
Run env: `ROCR_VISIBLE_DEVICES=0`, `LD_LIBRARY_PATH=$ROCM/lib:$ROCM/lib64`.

## Headline numbers

| Metric | Result | Notes |
|---|---|---|
| Decode (sustained) | **35.47 tok/s** | 1,024 tokens in 28.873s (`decode1024.log`) |
| Prefill 4K | **82.7 tok/s** | 4,096 tokens in 49.507s (`prefill_4k.log`) |
| Prefill 16K | **82.6 tok/s** | 16,384 tokens in 198.316s (`prefill_16k.log`) |
| Model load | ~17s | cold, per invocation |
| VRAM during decode | ~30.2 GiB / 32 GiB (94%) | stable, no drift/OOM (`vram_samples.txt`) |

## Plan / layout

- `plan --gpu-total-gib 32`: `expert_mode: pool`, 8,307 pool slots, experts 25.86 GiB,
  trunk 4.33 GiB, planned start 31.63 GiB of 32.00 budget.
- Runtime: trunk 4.33 GiB + experts 24.42 GiB (pool) + state 0.34 GiB; GPU used 30.00 of 31.98 GiB.
- RAM parking: 30.72 GiB pinned host RAM; 16 AVX2 CPU threads compute expert misses in place;
  promotion after 2 misses.

## Arch classification (why this is the Phase 2 target)

- gfx906 → `ArchClass::UNKNOWN` (no Vega class in `ncx_arch.hpp`) → `wmma_gemm=false`.
- Prefill runs the portable BF16-workspace path; decode runs FMA GEMV. Correct but unoptimized.
- Prefill is flat 4K→16K (~82.6 tok/s) → compute-bound on trunk GEMM, not attention scaling.
- Decode is 2.3× slower per token than prefill → per-step routing/fetch + same unoptimized GEMM.

## Files

- `info.txt`, `plan.txt` — model info + memory plan
- `decode1024.log` — sustained decode run (full startup log included)
- `vram_samples.txt` — rocm-smi VRAM samples during decode
- `prefill_4k.log`, `prefill_16k.log` — prefill runs
- `mtp_spec2.log` — MTP drafter A/B (plain vs speculative)

## MTP drafter (DMTP-5) — benchmarked, NOT a win on gfx906 (current build)

`NemoChonk-Nano-95B-A7B-DMTP5.strata` (1.00 GiB, SHA256 `af6e0322…aa86a` verified). Loaded via
`--dmtp5`: 512/512 experts (939 MiB), 2b proxy, INT8 KV ring, +1.072 GiB total, 0.4s.
Command: `spec2 --model Compact --dmtp5 DMTP5 --prompts prompts_mtp.json --gen 256` (4 prompts,
plain greedy then speculative in one process; `mtp_spec2.log`).

| Prompt | plain | spec | speedup | identical |
|---|---|---|---|---|
| capitals | 35.7 t/s | 32.5 t/s | ×0.91 | YES |
| python | 35.8 t/s | 35.1 t/s | ×0.98 | YES |
| list | 35.7 t/s | 34.7 t/s | ×0.97 | NO (diverges @114/256) |
| explain | 35.7 t/s | 34.5 t/s | ×0.97 | NO (diverges @105/256) |
| **TOTAL** | **35.7 t/s** | **34.0 t/s** | **×0.95** | 2/4 |

`tau 1.04`, `draft 0.13 ms/cycle`, **`verify 30.60 ms/cycle`**. Exit code 3 (parity check failed).

### Why it loses on gfx906
- **Verify costs more than a plain step.** Plain decode (M=1) runs the fast int8 GEMV path
  (~27.9 ms/token here). Speculative verify forwards M>1 tokens at once, which on gfx906 falls to
  the slow **dequant→bf16-workspace GEMM** path (30.6 ms/cycle). With `tau 1.04` (almost no draft
  acceptance) the extra cost per cycle is never repaid → ×0.95.
- **MTP drafting barely engages.** MTP fired in only ~14 of 843 cycles; the DMTP-5 drafter is
  loaded but acceptance is very low on this model/card.
- **Parity divergence (2/4 prompts).** The M=1 int8-GEMV path and the M>8 bf16-GEMM path accumulate
  differently on gfx906, so logits differ slightly, argmax flips, and greedy output diverges from
  plain. This is upstream behaviour on the unmodified build (not introduced locally); it is the same
  GEMM-path split that caps prefill.

### Conclusion
MTP/speculative decode is **off the table for now** on gfx906 — it is a small loss with the current
build. The single lever that fixes prefill (82 tok/s), spec verify, and the parity split at once is
the **Phase 2 int8 sdot4 trunk GEMM for M>8** (gfx906 has `v_dot4_i32_i8`; reference pattern in the
fork's `qdot.cuh` / inkling2 sdot4 kernels). Re-test MTP after that GEMM lands.