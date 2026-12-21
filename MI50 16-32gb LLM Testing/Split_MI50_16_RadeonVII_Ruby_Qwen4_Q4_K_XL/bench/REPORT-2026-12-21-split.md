# Qwen4-35B-A3B UD-Q4_K_XL — Ruby layer split across MI50 16 GB + Radeon VII (2026-12-21)

First run of Qwen4-35B-A3B UD-Q4_K_XL on this box's two 16 GB gfx906 cards in a
**Ruby layer split** (`G9_SPLIT`), measured against the **live single-card MI50 32 GB
stack** in the same session, same day, same harness.

## What was built

- **Engine:** Ruby v2.2.0 (`G0ldd1/ruby-gfx906` @ `9761cca`, tag `v2.2.0`), built
  fresh from GitHub upstream (worktree `~/ai/ruby-gfx906-220`, `build-gfx906`,
  gfx906, Release, TheRock clang, ROCm core-10.0). Upstream `main` had moved past
  the local v2.1.3 clone; v2.2.0 is the tagged head.
- **Model:** Qwen4-35B-A3B Unsloth UD-Q4_K_XL (2 shards) + `mmproj-BF16` (CPU
  backend) + `mtp-Qwen4-35B-A3B-1207-Q8_0.gguf`.
- **Split:** `G9_SPLIT=0,1` → Ruby picked **K = 23** from free memory:
  layers 0–22 on the **MI50 16 GB** (`0d:00.0`, HIP 1, the card swapped in
  2026-12-21), layers 23–39 **and the output head** on the **Radeon VII**
  (`08:00.0`, HIP 2).
- **Server:** ctx 65536/slot, 1 slot, q8_0 KV, `--mtp auto` → depth 4, gap 4,
  draft vocab 65536, controller off. Engine `127.0.0.1:<port>`, chat page `:<port>`.
  Run script: `~/ai/run-ruby-vii-mi50-16-qwen4-q4kxl-split.sh`.
- **Fit (from the server log):** card 0 weights 12.6 GB + buffers 2.2 GB, card 1
  weights 12.1 GB + buffers 2.1 GB; most that fits `--ctx 325632`. VRAM at rest:
  **13756 / 16368 MiB** (MI50 16 GB) and **13382 / 16368 MiB** (VII) — ~2.6–3 GiB
  headroom each. The 32 GB MI50 (29298 MiB, live stack) was untouched.
- **Smoke:** greedy `17*23=` → `17 × 23 = 391` (in `reasoning_content`; thinking
  model). PASS.
- Mode choice per upstream `docs/multi-gpu.md`: the layer split is **the** mode for
  two 16 GB cards — the one the release gate checks on two cards capped at 16 GB,
  replies byte-identical to one card, and the one that fits UD-Q4_K_XL on 2×16 GB.
  Tensor split is refused on Qwen4; row split (`G9_RSPLIT`) is Qwen4-only but not
  gate-checked at the 16 GB cap. DFlash2 is **not compatible with the layer split**
  (single card, `--cards` or row split only), so this engine runs MTP-only.

## Baseline (same session)

The live production stack: Ruby **v2.1.3** (`9271139`, `build-v213`), single
**MI50 32 GB** (`10:00.0`, HIP 0), ctx 262144, q8_0 KV, `--mtp auto` (depth 4),
1 slot, port <port>. **No DFlash2** — the running process is the base
`run-ruby-qwen4-q4kxl.sh` (pidfile match, no `--dflash` flag, no `G9_DFLASH` env);
the KB's "dflash currently running" note was stale. So this is MTP-vs-MTP.

## Harness

`bench-ruby-split-q4kxl.py` (copy in `run-2026-12-21/`): metrics-delta measurement
(`llamacpp:prompt_tokens_total` / `prompt_seconds_total`, `tokens_predicted_total` /
`tokens_predicted_seconds_total`) around `/v1/chat/completions` requests at temp 0,
a random sentinel appended to defeat the prefix cache, prompts built from repo docs
and verified against `/tokenize`. Two runs per probe per server; the live server was
verified idle (counters static over 5 s) before its probes.

## Results

| Probe | Split 2×16 GB (v2.2.0) | Single 32 GB (v2.1.3) | Split Δ |
|---|---|---|---|
| Prefill 4096, run 1 | **1949.2 tok/s** | 1310.5 tok/s | +48.7 % |
| Prefill 4096, run 2 | **2039.6 tok/s** | 1327.7 tok/s | +53.6 % |
| Prefill 16384 | **2405.3 tok/s** | 1341.1 tok/s | +79.4 % |
| Decode 128, MTP depth 4 (3 runs) | 168.7 / 171.0 / 168.2 tok/s | 175.4 / 175.4 / 175.5 tok/s | −2.5 … −4.2 % |

Raw logs: `bench-split-run{1,2}.log`, `bench-split-16k.log`, `bench-32gb-run{1,2}.log`,
`bench-32gb-16k.log`, `server-fit-smoke.log` in `run-2026-12-21/`.

### Cross-references

- **Upstream 2×MI50 32 GB layer split** (2026-12-09, `docs/multi-gpu.md`): prefill
  4096 = 2320 tok/s, decode MTP 1 = 144.2 tok/s. Our 2×16 GB lands at 1949–2040 @4k
  and 2405 @16k prefill; decode 168–171 is with MTP **depth 4** (their table is MTP 1,
  not directly comparable).
- **Upstream user report** (2× Radeon Pro VII 16 GB, PCIe 3.0 x8): 21k-token prompt
  prefill 2116–2141 tok/s — our 2405 @16k is in the same range; the Radeon VII's
  256 MB BAR is irrelevant because layer-split state goes through host memory (no
  P2P), which is exactly why the mode works on boards with small BARs.
- **KB §5.14** (32 GB single, server path): prefill 1,297–1,374, decode ~167 —
  our 1310–1328 / 175.4 is consistent.
- **llama.cpp-gfx906 same model** (2026-12-21 KB records): VII decode 53.9, MI50 16 GB
  decode 57.6–58.6, prefill 619–676. The Ruby split's 168–171 decode is ~2.9–3.0×
  the llama.cpp VII decode.

## Caveats

1. **Build versions differ** (v2.2.0 split vs v2.1.3 single). The prefill gap is
   dominated by the split mechanism — upstream shows the same shape on identical
   builds (1574 → 2320 tok/s, 2×32 GB) — but the version effect is not isolated here.
2. **Both servers run 1 slot.** The split's multi-chat advantages (`G9_SPLIT_PIPE`,
   `G9_SPLIT_FIFO`) are not exercised; upstream measured 423 vs 276 tok/s aggregate
   at 8 concurrent requests on 2×32 GB.
3. **Single-chat decode is slightly slower on the split** (−2.5…−4.2 %), matching
   upstream's note: "A single chat does not get faster: each token still passes every
   layer one after the other." The split pays off for long prompts and several chats.
4. The split server's ctx is 65536/slot as configured (fit ceiling 325,632); the live
   stack runs 262,144. Context size does not affect these throughput probes.
5. The Radeon VII is untested upstream on this path (same chip as MI60/MI50); the
   2×Pro VII user report backs the configuration.

## Verdict

The layer split **works and is the right mode for two 16 GB cards**: UD-Q4_K_XL fits
with ~2.6–3 GiB headroom per card, replies are byte-identical to one card by design,
and prefill beats the live 32 GB single card by **+49 % @4k growing to +79 % @16k**
while single-chat decode gives up only **2.5–4 %**. For long-prompt / agent workloads
the split is a clear win on the two idle 16 GB cards; for single-chat decode the 32 GB
card stays slightly ahead.