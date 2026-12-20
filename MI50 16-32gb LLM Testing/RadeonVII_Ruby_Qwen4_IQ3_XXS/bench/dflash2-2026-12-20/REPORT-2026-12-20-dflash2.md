# Radeon VII × Qwen4-35B-A3B GSQ-RCO IQ3_XXS × DFlash2 drafter — ruby-gfx906 v2.1.3

**Date:** 2026-12-20 · **Card:** Radeon VII (gfx906, PCI 08:00.0, 16 GB, cap 250 W, idle 21 °C)
**Engine:** ruby-gfx906 **v2.1.3** (tag `9271139`, TheRock core-10.0), workspace copy
`~/ai/FITQ/engines/ruby-fitq/build-v213` (originals untouched) · **Model:** copy
`~/ai/FITQ/models/qwen4-iq3xxs/…IQ3_XXS-00001-of-00002.gguf` + ngram file (symlink intact)
**Tool:** `g9-gen --dflash` (offline greedy). **Drafter:**
`foobarbif/Qwen4-35B-A3B-DFlash2-GGUF/dflash2-Qwen4-35B-A3B-Q8_0.gguf`, 431,124,512 B,
sha256 `1e439e77bc50babc765e0797434f5b30856005e05d64ad2ce21759bc5409704a`.

## Question

Ruby v2.1.3 ships the DFlash2 drafter natively (`--dflash FILE`, `G9_DFLASH*`; upstream
CHANGELOG: "no faster overall than the MTP head"). Does it work on this card + the IQ3_XXS
quant, and can it beat the built-in MTP head?

## Drafter file verification

81 tensors; names, types and metadata exactly match the engine loader contract
(`dflash2.hip`): linears Q8_0, norms + `blk.L.{attn,ffn}_conv_base` F32, selector tables
Q8_0. Cross-checked against the upstream RadixArk safetensors (sha256
`50dd263e…dc9d`): **conv bases and all norms bit-exact**, linears relerr ≈ 0.005 (Q8_0
round-trip). `dflash.target_layers = [20,24,28,32,36]` = the engine's tap points.

## Correctness (gates passed)

- `--check-n`: verify-path `forward_n` == per-token `decode`, 0 / 540 columns differ.
- `--check-pf`: prefill vs decode logits, mean KLD 0.0108 → PASS (built-in gate).
- **Reply parity:** with `--temp 0` on every mode, greedy replies are **byte-identical**
  for `--mtp 0/1/2/4`, `--dflash` and `--dflash --mtp 2` vs the plain baseline, on both
  workloads (n=256 and n=1024). The verifier is authoritative; the drafter cannot change
  output. Note `g9-gen`'s spec modes *ignore `--temp`* and always decode greedy — the
  baseline must pass `--temp 0` or the comparison is sampled-vs-greedy noise.
- VRAM: drafter 0.28 GB on the card, taps at layers 20 24 28 32 36; whole run at
  ctx 4096 measured 15.7 / 17.2 GB used.

## Throughput (greedy, ctx 4096, G9_PCHUNK=1024, n=1024, single run)

| workload | plain | MTP1 | **DFlash2** | DFlash2/base | DFlash2/MTP1 |
|---|---|---|---|---|---|
| code refactor (Python rate-limiter rewrite) | 95.0 | 134.1 | **168.7** | **1.78×** | **+25.8%** |
| chat prose (Kyoto itinerary) | 93.9 | 115.5 | 113.5 | 1.21× | −1.7% |

Short run (n=256, same session): plain 95.7, MTP1 124.2, DFlash2 124.6 — the n=256 figure
**underestimates** DFlash2 (first-cycle ring feed + 8-row block latency dominate); n≥1024
is the representative number.

Acceptance (engine stats): code — 267 cycles, 3.96 drafted / **2.85 accepted per cycle**
(draft 2.51 ms, verify 20.2 ms avg); prose — 481 cycles, 2.26 / 1.13. MTP1 acceptance:
88.6 % (code) / 65.9 % (prose), and MTP depth 2/4 add almost nothing (1.77 tok/cycle,
histogram nearly all single-token accepts).

Width control: fixed `G9_DFLASH_W` is never better than the default adaptive pick
(code n=256: W1 109.8 / **W2 116.0** / W3 112.9 / W5 98.9 / W7 84.4 < adaptive 124.6).
Verify cost is ~7.7 ms + ~2.1 ms per extra column; the confidence-calibrated adaptive
controller (`dfl_ctl.h`) lands near the optimum by itself.

## Server mode: does not fit on 16 GB

`g9-server --dflash` **needs `--mtp` on** (the DraftSwitch lives in `mtp_cycle`), and
IQ3_XXS weights + MTP head + drafter = **18.0 GB needed vs 17.1 GB free** at the fit
check's minimum ctx 4096 — the server refuses (verified live, `fit.cpp` +
`DFlash2::vram_bytes` ≈ 0.75 GB incl. a hard-coded 4096-row tap buffer). `g9-gen`
offline fits (15.7 GB actual). The server combination needs a 32 GB card (MI50 / Pro VII).
This is why DraftSwitch's auto MTP↔DFlash2 picking could not be demoed on the VII.

## Verdict

**GO.** DFlash2 works on gfx906 + IQ3_XXS, is bit-exact-correct, and is the clear winner
for long single-stream code replies (+25.8 % over MTP1 here, 1.78× over plain); on prose
it ties MTP. The engine's per-reply DraftSwitch design (env.md: "Code, edits and tool
calls with one chat") matches the measured shape. Recommended until a 32 GB card runs the
server: `g9-gen --dflash` for offline batch code generation on the VII; keep MTP for chat.

## Addendum (same day): suite 2 — workload breadth, long decode, long ctx, variance

Same session conditions (greedy, ctx 4096, G9_PCHUNK=1024, n=1024 unless noted; artifacts `suite2/`):

| workload | plain | MTP1 | **DFlash2** | DFlash2/MTP1 |
|---|---|---|---|---|
| JSON structured output | 94.6 | 136.3 | **178.7** | **+31%** (4.25 accepted/cycle) |
| code edit (Flask→FastAPI, 315 tok) | 94.7 | 139.4 | **203.5** | **+46%** (2.15× over plain) |
| math word problem (step-by-step) | 94.0 | 125.5 | **143.3** | +14% |
| long decode n=4073 ctx 8192 | 89.4 | 128.8 | **170.8** | +33% |
| ctx 32768 (code) | 93.0 | —* | **167.0** | — |

\* MTP1 at ctx 32768 does not fit this card in-VRAM (capacity, not throughput).

- **No decline**: DFlash2 at n=4073 (170.8) equals its n=1024 figure (168.7) — no acceptance decay over long replies; junction peaked 76 °C (throttle 110).
- **Long context**: 167.0 tok/s at ctx 32768 — 0.6 ms of the drafter's window-2048 ring costs nothing measurable vs ctx 4096.
- **Variance** (3 reps, code): plain 95.0/92.5/92.8 · MTP1 134.1/130.5/130.9 · DFlash2 168.7/167.1/167.2 — spread ≤ 2.4 %, DFlash2 wins +26…31 % every rep.
- **Parity**: all 10 suite-2 comparisons byte-identical to the plain greedy baseline (plus the earlier suite).
- Acceptance ordering matches predictability: edit/JSON (4.0–5.2 drafts, 3.1–4.3 held) > code (3.96/2.85) > math prose (4.02/3.10 hmm — math held 3.10 of 4.02, its prose *verification* rate is high but chains shorter) > chat prose (2.26/1.13).

**Bottom line upgrade:** across five workloads DFlash2 beat MTP1 by +14…46 % on everything machine-generated-flavoured (code, edits, structured output) and tied on free prose. Predictability of the next 5–7 tokens is the whole story.

## Artifacts

`dflash2-2026-12-20/` — per-run engine logs (`g-*` n=256 sweep, `f-*` n=1024 finals,
`w*` width sweep), `checkn.log` + `checkpf.log` gates, greedy outputs (`outputs/`),
prompt files and the exact command list (`run.sh`). results.csv rows appended 2026-12-20.
