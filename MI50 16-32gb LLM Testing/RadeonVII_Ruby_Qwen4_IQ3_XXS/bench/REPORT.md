# ruby-gfx906 v2.1.3 on a single 16 GB Radeon VII — deep evaluation
**Model:** Qwen4-35B-A3B GSQ-RCO IQ3_XXS · **Card:** Radeon VII (gfx906, 08:00.0, 250 W cap) · **Date:** 2026-12-18
**Harness:** `deep.py` (this dir) — metrics-delta method, unique leading number per prompt (prefix cache cannot inflate rates), actual token counts from the engine.

## 1. Correctness & sanity
- `17*23 → 391` on every config; `/health` ok; load ~10–17 s.
- **Greedy consistency:** host-KV @ 262,144 vs in-VRAM @ 32,768 produce **byte-identical `reasoning_content`** on all four ladder stages (short / 2.5k / 6.3k / 25k prompt tokens). The engine's "identical output" claim holds on this card.

## 2. Host-KV mtp0 @ ctx 262,144 (recommended default)
Fit: `weights 14.1 GB + buffers 2.9 GB + KV 1 KiB/token × 262144: 17.1 of 17.1 GB free (most that fits: --ctx 262144)` · `host KV: 3.5 GB host RAM a slot` · VRAM 15.9/17.2 GB.

| prompt (actual tok) | prefill tok/s | decode tok/s |
|---|--:|--:|
| 79 | 406.8 | 96.0 |
| 2,529 | 697.5 | 90.4 |
| 6,279 | 713.9 | 87.8 |
| 25,029 | 716.0 | 87.1 |
| 49,579 | 710.4 | 85.3 |

- **Prefill flat 697–716 tok/s from 2.5k to 49.6k** — no degradation at the full ceiling (79-tok rung is fixed-overhead dominated, same shape as §5.12).
- Decode follows the known depth curve (96.0 short → 85.3 @ 49.6k; §5.12 measured 86.9 @ 51.6k).
- **Prefix cache:** same 2,529-tok prompt twice → `2528 reused`, read 0.01 s, wall 0.4 s vs 4.0 s.
- **5-min sustain:** 52 iters, prefill 693 → 693, decode 88.8 → 88.8 tok/s — dead flat. Junction max 95 °C (a first run right after the ladder peaked 104 °C, identical throughput; throttle is 110 °C). Power **137 W avg / 171 W max** vs 250 W cap.

## 3. In-VRAM comparison
| config | ctx | prefill (2.5k / 6.3k) | decode | verdict |
|---|--:|---|---|---|
| mtp0 | 32,768 | 694.8 / 716.5 | 89.7 / 89.5 | ties host-KV; 51k prompt does not fit |
| mtp0 | 7,168 | 837.3 / 858.4 | 89.7 / 89.5 | fastest prefill measured; small alloc |
| mtp1 auto | 7,168 | **168.6 / 169.2** | 119.0 / 119.0 | prefill collapse (finding below) |
| mtp1 + `G9_PCHUNK=1024` | 7,168 | 810.9 / 829.9 | 120.2 / 116.7 | fix verified; VRAM 16.5/17.2 GB |

In-VRAM prefill scales inversely with allocated ctx (837–858 @ 7k → 695–722 @ 32k), landing exactly on §5.12's sweep (842@4096 / 841@8192 / 792@16384 / 704@32768). Host-KV is flat ~700–725 at every alloc — the ring copy costs ~15% vs small-ctx in-VRAM but buys immunity to the 40k–48k collapse band and the 47,104 in-VRAM ceiling.

## 4. Finding: MTP1 prefill collapse (root-caused)
With `--mtp 1`, prefill collapsed to ~165 tok/s (4.8× slower). Not the test prompt (natural-prompt A/B: 164.7), not thermal, not metrics (server log: `read 15.00 s` for 2,529 tok is real GPU time).

**Cause:** the constructor's shrink-to-fit loop (`qwen35.hip` ~L2542 — halve the prefill chunk until buffers + 1.5 GB spare fit) trips on the MTP head's +0.48 GB of weights and picks a chunk so small that weight re-reads dominate. The mtp0 paths never shrink.

**Fix:** `G9_PCHUNK=1024` sets the chunk exactly and skips the loop (1024 = the fitter's own default, `fit.cpp CHUNK`): prefill **799.8–830 tok/s**, decode unchanged, VRAM 16.5/17.2 GB — fits. The run script now pins `G9_PCHUNK=1024` when `MTP!=0`. Worth reporting upstream (the shrink loop's 1.5 GB spare is over-conservative on 16 GB cards where the fitter already sized for chunk 1024).

## 5. Sweet spot — this card, this model
| use case | config | numbers |
|---|---|---|
| **General / long context** | **host-KV mtp0 @ 262,144** (script default) | ~700–716 prefill flat, 85–96 decode, no collapse band, prefix cache, 3.5 GB host RAM |
| **Fast short chat** | in-VRAM mtp1 @ 7,168 + `G9_PCHUNK=1024` (`MTP=1`) | decode 117–127 (+30%), prefill 811–830, ctx caps at 7k |

- Host-KV @ 262k **strictly dominates** in-VRAM @ 32k: same speed, 8× the context, no collapse band anywhere.
- In-VRAM mtp0 only wins prefill at small alloc (837–858 @ 7k, ~3% over MTP1+fix); MTP1+fix is the better chat config (decode matters more than 3% prefill).
- MTP1 + host-KV does not fit 16 GB (§5.11) — the +30% decode is only available at the 7k ctx price.

## 6. Engine verdict
ruby-gfx906 v2.1.3 on a single 16 GB Radeon VII with IQ3_XXS is **solid for its class**: flat ~700 tok/s prefill at any ctx under host-KV, 85–96 decode, correct greedy output across KV paths, working prefix cache, thermally comfortable (≤104 °C junction, ≤171 W under sustained load, no throttle). The one real defect found — the MTP1 chunk auto-shrink — has a one-env-var fix. The in-VRAM QSA large-ctx prefill collapse (§5.12, issue draft in `~/ai/reports/`) remains the engine's known weakness on gfx906; host-KV routes around it completely.

## Artifacts
- `hostkv-262k/` — first 262k run: sanity, ladder, reuse, sustain (junction-only)
- `hostkv-262k-final/` — final-config sustain with power (units corrected: values are watts)
- `invram-32k/`, `invram-mtp0-7k/`, `invram-mtp1-7k/` (auto, collapsed), `invram-mtp1-7k-pchunk1024/` (fixed)
- `console-*.log` — per-config engine logs (fit lines, host-KV lines, slot timings)
- `ladder-*.txt` — console transcripts