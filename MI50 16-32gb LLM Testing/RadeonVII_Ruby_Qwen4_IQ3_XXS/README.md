# Qwen4-35B-A3B IQ3_XXS on one Radeon VII — deep evaluation

Ruby gfx906 v2.1.3 host-KV evaluation of Qwen4-35B-A3B GSQ-RCO IQ3_XXS on one real
16 GB Radeon VII: the 262,144 ceiling, prefill/decode curves, prefix cache, sustained
load, thermals, and the in-VRAM / MTP1 comparison.

| | |
|---|---|
| Card | AMD Radeon VII, PCI `0000:08:00.0`, 16368 MiB, gfx906, wave 64 |
| Power cap | 250 W, read and printed, never changed (sustained load: 137 W avg / 171 W max) |
| CPU | Xeon E5-2697 v4 |
| Ruby | v2.1.3, commit `9271139` (`build-v213/`, gfx906-only bundle) |
| ROCm | TheRock core-10.0 (`rocm-gfx906/`) |
| File | `Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf`, 15537914144 bytes (`ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF`) |
| N-gram table | shard 2 = `Qwen4-35B-A3B-ngram-Q8_0.gguf`, 21.76 GB, host mmap (PLE) |
| SHA-256 | `6c9edd5ee7913f23bb57160408b0f9c7acf9d92354b84dcaba7bdbc0a0e5b033` (shard 1) |
| Date | 2026-12-18 |

This is the card itself. No VRAM limit was applied to a larger GPU. The 32 GB MI50 in
the same machine (serving a separate model) was left idle; every number here is
single-card on the VII. IQ3_XXS is the only Qwen4 quant that fits 16 GB (IQ4_XS 20.5 GB
/ Q4_K_XL 24.7 GB / Q5_K_XL 27.8 GB shard-1 all exceed the card).

## Protocol

Server: `g9-server MODEL --ctx 262144 --kv q8_0 --mtp 0 --slots 1` with
`G9_KV_HOST=1` (the recommended config; `KV_HOST=` / `MTP=` / `CTX=` overrides for the
comparison runs). Harness `bench/deep.py`: non-streaming greedy completions
(temperature 0); prefill/decode tok/s read from the engine's own cumulative `/metrics`
counters around each request; every stage prompt carries a unique leading number so the
prompt-prefix cache cannot inflate a rate. Actual token counts come from the engine,
never estimated. Cool-down protocol (idle + 60 s + junction ≤ 40 °C) before timed
phases. Junction/power sampled from sysfs hwmon during the sustained run.

## Results — host-KV mtp0 @ ctx 262,144 (recommended config)

Fit: `weights 14.1 GB + buffers 2.9 GB + KV 1 KiB a token x 262144: 17.1 of 17.1 GB
free (most that fits: --ctx 262144)`; `host KV: 3.5 GB host RAM a slot`; VRAM
15.9/17.2 GB. The 262,144 ceiling holds end-to-end.

| prompt (actual tok) | prefill tok/s | decode tok/s |
|---|--:|--:|
| 79 | 406.8 | 96.0 |
| 2,529 | 697.5 | 90.4 |
| 6,279 | 713.9 | 87.8 |
| 25,029 | 716.0 | 87.1 |
| 49,579 | 710.4 | 85.3 |

- Prefill flat **697–716 tok/s from 2.5k to 49.6k** prompt tokens; the 79-token rung
  is fixed-overhead dominated.
- **Prefix cache works under host-KV:** the same 2,529-token prompt sent twice →
  `2528 reused`, read 0.01 s, wall 0.4 s vs 4.0 s first.
- **5-min sustained load:** 52 iterations, prefill 693 → 693, decode 88.8 → 88.8
  tok/s — dead flat. Junction max 95 °C (a first run right after the ladder peaked
  104 °C, identical throughput; throttle is 110 °C). Power 137 W avg / 171 W max.
- **Greedy consistency:** host-KV @ 262,144 vs in-VRAM @ 32,768 produce
  byte-identical `reasoning_content` on all four ladder stages.

## Results — comparison configs

| config | ctx | prefill (2.5k / 6.3k) | decode | notes |
|---|--:|---|---|---|
| host-KV mtp0 | 262,144 | 697.5 / 713.9 | 90.4 / 87.8 | flat to 49.6k; 3.5 GB host RAM |
| in-VRAM mtp0 | 32,768 | 694.8 / 716.5 | 89.7 / 89.5 | ties host-KV; 51k prompt does not fit |
| in-VRAM mtp0 | 7,168 | 837.3 / 858.4 | 89.7 / 89.5 | fastest prefill measured; small alloc |
| in-VRAM mtp1, auto chunk | 7,168 | **168.6 / 169.2** | 119.0 / 119.0 | prefill collapse (finding below) |
| in-VRAM mtp1 + `G9_PCHUNK=1024` | 7,168 | 810.9 / 829.9 | 120.2 / 116.7 | fix verified; VRAM 16.5/17.2 GB |

In-VRAM prefill scales inversely with allocated ctx (837–858 @ 7k → 695–722 @ 32k),
landing on the earlier sweep (842 @ 4096 / 841 @ 8192 / 792 @ 16384 / 704 @ 32768).
Host-KV stays flat ~700–725 at every alloc — the host↔device ring copy costs ~15% vs
small-ctx in-VRAM, and buys immunity to the 40k–48k in-VRAM prefill-collapse band
(see `../RadeonVII-in-VRAM-QSA-prefill-anomaly.md`; host-KV unaffected, confirmed here).

## Finding: MTP1 prefill collapse (root-caused)

With `--mtp 1`, prefill collapsed to ~165 tok/s (4.8× slower). Not the test prompt
(natural-prompt A/B: 164.7), not thermal, not a metrics artifact (server log:
`read 15.00 s` for 2,529 tok is real GPU time).

**Cause:** the constructor's shrink-to-fit loop (`qwen35.hip` ~L2542 — halve the
prefill chunk until buffers + 1.5 GB spare fit) trips on the MTP head's +0.48 GB of
weights and picks a chunk so small that weight re-reads dominate. The mtp0 paths
never shrink.

**Fix:** `G9_PCHUNK=1024` sets the chunk exactly and skips the loop (1024 is the
fitter's own default, `fit.cpp CHUNK`): prefill recovers to 799.8–830 tok/s, decode
unchanged, VRAM 16.5/17.2 GB — fits. The run script pins `G9_PCHUNK=1024` when
`MTP!=0`. Upstream-worthy: the loop's 1.5 GB spare is over-conservative on 16 GB
cards where the fitter already sized for chunk 1024.

## Sweet spot — this card, this model

| use case | config | numbers |
|---|---|---|
| general / long context | **host-KV mtp0 @ 262,144** | ~700–716 prefill flat, 85–96 decode, no collapse band, prefix cache |
| fast short chat | in-VRAM mtp1 @ 7,168 + `G9_PCHUNK=1024` | decode 117–127 (+30%), prefill 811–830, ctx caps at 7k |

Host-KV @ 262k strictly dominates in-VRAM @ 32k: same speed, 8× the context, no
collapse band anywhere. MTP1 + host-KV does not fit 16 GB, so the +30% decode is only
available at the 7k ctx price.

## DFlash2 drafter (2026-12-20)

`g9-gen --dflash` with the community Q8_0 drafter (foobarbif, sha256 `1e439e77…704a`,
the same file the MI50 server run uses). Server mode does not fit 16 GB (MTP head +
drafter = 18.0 vs 17.1 free), so this is the offline tool; replies are byte-identical
to plain greedy in every mode (verifier authoritative).

- **Morning round** (`bench/dflash2-2026-12-20/`): first native-DFlash2 measurements —
  code +25.8% over MTP1 (168.7 vs 134.1 tok/s, 1.78× plain), edit +46%, JSON +31%,
  prose tie; correctness gates (`--check-n` 0/540, `--check-pf` KLD 0.0108) pass.
- **Deep re-run** (`bench/dflash2-deep-2026-12-20/`): same-session three-way across all
  five workloads — plain 93–95 / MTP1 117–137 / **DFlash2 114–204** tok/s; DFlash2 beats
  MTP1 by **+15…+48%** on machine-flavoured output (edit 203.5, JSON 177.2, code 167.4,
  math 145.0) and loses 2.3% on free prose (113.8 vs 116.5 — where the 32 GB server's
  DraftSwitch would pick MTP). Reproduces the morning within ±1.2%. The MTP1 head caps
  at 1.66–1.96 tok/cycle on every workload; DFlash2's 7-wide drafting accepts 1.1–4.3
  — predictability of the next tokens is the whole story. Tap-feed prefill cost is a
  near-constant 0.12–0.22 s (−0.6% at 25k prompts); adaptive width beats the full
  W=1–7 sweep; `G9_DFLASH_LOOKUP=0` neutral; 23-reply sustain flat (139.8 tok/s mean,
  acceptance 1.94→1.93); junction max 89 °C / 191 W of the 250 W cap; VRAM 15.7/17.2 GB.
- **Head-depth test** (`bench/head-depth-2026-12-20/`): can the 16 GB card host a head
  strong enough to neutralize DFlash2? No — the MI50's separate Q8_0 depth-4 head is
  **refused by the fit gate** (needs 17.3 of 17.1 GB), and head+drafter (18.0 GB) does not
  fit either, so the VII's DFlash2 is necessarily drafter-only. The built-in head at
  `--mtp 2/4` (SpecCtl: adaptive depth-2 + n-gram lookup; `--mtp 2`≡`--mtp 4`, ceiling is 2)
  is the strongest head the card has — code 145 / edit 184 / JSON 161 / math 134 tok/s, vs
  `--mtp 1`'s 131/137/134/126. Against it DFlash2's margin **shrinks from +15…+48% to
  +8…+15%** (code 167.1, edit 203.9, JSON 177.7, math 144.8) but is **not neutralized** —
  the drafter still wins every machine workload, loses prose (−3.4%). Full neutralization
  (~0%) needs the 32 GB separate head. Head strength decides the drafter's value,
  monotonically: depth-1 → +15…+48%, SpecCtl depth-2 → +8…+15%, separate depth-4 → ~0%.

## Engine verdict

ruby-gfx906 v2.1.3 on a single 16 GB Radeon VII with IQ3_XXS is solid for its class:
flat ~700 tok/s prefill at any ctx under host-KV, 85–96 decode, correct greedy output
across KV paths, working prefix cache, thermally comfortable (≤104 °C junction,
≤171 W sustained, no throttle). The one real defect found — the MTP1 chunk
auto-shrink — has a one-env-var fix. The in-VRAM QSA large-ctx prefill collapse
remains the engine's known gfx906 weakness; host-KV routes around it completely.

## Artifacts

`bench/` holds everything: `REPORT.md` (the full write-up), `deep.py` (harness),
per-config result JSON + response text (`hostkv-262k/`, `hostkv-262k-final/`,
`invram-32k/`, `invram-mtp0-7k/`, `invram-mtp1-7k/`, `invram-mtp1-7k-pchunk1024/`),
console transcripts (`ladder-*.txt`, `sustain-*.txt`), per-config engine logs
(`console-*.log`: fit lines, host-KV lines, slot timings), and the two DFlash2 rounds
(`dflash2-2026-12-20/`, `dflash2-deep-2026-12-20/`). `bench/results.csv`
carries the headline rows.