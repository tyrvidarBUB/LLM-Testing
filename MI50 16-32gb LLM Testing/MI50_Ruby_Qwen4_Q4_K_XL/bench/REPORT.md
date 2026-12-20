# ruby-gfx906 v2.1.3 on a single 32 GB Instinct MI50 — Qwen4-35B-A3B UD-Q4_K_XL
**Model:** Qwen4-35B-A3B Unsloth UD-Q4_K_XL (2 shards, 33.75 GiB) + MTP depth-4 draft · **Card:** Instinct MI50 32 GB (gfx906, 10:00.0, 225 W cap) · **Date:** 2026-12-19
**Harness:** `deep.py` (this dir) — metrics-delta method, unique leading number per prompt (prefix cache cannot inflate rates), actual token counts from the engine. Same protocol as the 2026-12-18 Radeon VII IQ3_XXS report.

## 0. Provenance & method notes
- **Self-benchmark:** the run was conducted by the serving model's own agent session (OpenCode) through the harness. The engine was **not restarted** — this is the live serving config. The session issued no requests during any phase (each phase ran as one foreground command), and the metrics deltas are verified clean: every stage's prompt-token delta matches the expected prompt size exactly (79 / 2,529 / 6,279 / 25,029 / 49,579 — identical actual counts to the Radeon VII run's same prompts).
- **No cool-down:** the card was live-serving; junction at run start 67 °C (the VII protocol idled to ≤40 °C first). Throughput was flat regardless (§4).
- **Thinking on** at the template default (high): decode tokens include `reasoning_content`. Harness forces temperature 0 (greedy).
- **MTP-off arm not measured:** it would require an engine restart, which would drop the serving session. Decode numbers below include MTP depth-4 speculation; the engine-reported accepted-drafts-per-cycle is in the ladder table.
- Vision (BF16 mmproj, CPU encoder) is loaded but not exercised — text suite.
- The 33.75 GiB GGUF does not fully fit 32 GiB: VRAM sits at 28.6/32.0 GiB used (stable before and after the run) and the engine keeps part of the tensors host-resident (server RSS 27.9 GiB, includes mmap'd GGUF pages). The fit line was not captured — the engine writes to its serving terminal.

## 1. Correctness & sanity
- `17*23 → 391`, `finish_reason: stop`, 0.16 s wall. `/health` ok.

## 2. Ladder — live config (ctx 262,144, q8_0 KV, `--mtp auto`)

| prompt (actual tok) | prefill tok/s | decode tok/s | accepted drafts/cycle |
|---|--:|--:|--:|
| 79 | 650.4 | 172.7 | 1.02 |
| 2,529 | 1,296.8 | 157.6 | 0.97 |
| 6,279 | 1,356.2 | 170.9 | 1.15 |
| 25,029 | 1,373.6 | 175.4 | 1.29 |
| 49,579 | 1,367.6 | 165.8 | 1.17 |

- **Prefill flat 1,297–1,374 tok/s from 2.5k to 49.6k** — same shape as the Radeon VII report (flat, no degradation at depth); the 79-tok rung is fixed-overhead dominated. The 49.6k prompt prefills in 36.3 s.
- Decode 157.6–175.4 tok/s across the ladder. The 128-token stages are noisy at this resolution; the 97-iteration sustain run (§4) is the stable estimate: **~160–177 tok/s, mean ≈ 167**.
- MTP depth-4 drafts accept ~1.0–1.3 tokens/cycle on these prompts. The mtp0 baseline is not measured here (see §0), so the MTP speedup factor is unknown from this run.

## 3. Prefix cache
Same 2,529-tok prompt twice: first 2.1 s (2,529 tok processed); second **2,528 reused** (`ruby_prompt_tokens_reused_total` delta), 1 tok processed, read 0.01 s, wall **0.2 s vs 2.1 s**. Works on this config.

## 4. 5-min sustain
97 iterations (2,529-tok prompt + 192-tok gen each): prefill **1,298 → 1,298** tok/s, decode **166.3 → 169.7** tok/s — dead flat, no drift. Junction max **88 °C** (last sample 76 °C). Power **155.9 W avg / 221 W max** against the 225 W cap. No throttle behavior visible (throughput flat end-to-end).

## 5. Comparison — same harness, same engine build

| | Radeon VII 16 GB + IQ3_XXS (12-18) | MI50 32 GB + UD-Q4_K_XL (this run) | ratio |
|---|--:|--:|--:|
| prefill, 2.5k–49.6k | 697–716 | 1,297–1,374 | ~1.9× |
| decode (ladder range) | 85.3–96.0 | 157.6–175.4 | ~1.85× |
| sustain prefill / decode | 693 / 88.8 flat | 1,298 / 166–170 flat | ~1.9× |
| junction max / power avg | 95 °C / 137 W | 88 °C / 156 W | — |

Different quant (14.5 GiB IQ3_XXS vs 33.75 GiB Q4_K_XL) and different card — the ratio mixes both. Directional cross-check against the 2026-12-14 two-card MI25 run of the **same UD-Q4_K_XL** (different harness, `bench.sh` pp512 + `g9-gen` ×3: pp512 855.8–862.7, decode mtp1 124.1–125.8): one MI50 leads on both decode (157–175 vs 124–126) and prefill at 2.5k+ (1,297+ vs ~856 @ 512 tok).

## 6. Engine verdict
ruby-gfx906 v2.1.3 on a 32 GB MI50 with UD-Q4_K_XL + MTP depth-4 is **the strongest Qwen4-35B-A3B setup on this box**: flat ~1,300 tok/s prefill to 49.6k (ctx ceiling 262,144), ~167 tok/s decode with thinking on, working prefix cache, dead-flat 5-min sustain, thermally comfortable (≤88 °C junction, 156 W avg of 225 W). The card holds the model with partial host residency and shows no collapse behavior. Not measured here: the mtp0 baseline and any ctx beyond 49.6k prompts (the 262,144 ceiling is the launcher's configured context, untested end-to-end in this run).

## Artifacts
- `run-2026-12-19/` — `sanity.json`, `ladder-mi50-q4kxl.json` + `resp-*.json` (metrics delta, timings incl. drafts/cycle, response message), `reuse.json`, `sustain.json` (per-sample junction/power trajectory)
- `deep.py` — the harness (adapted from `../../RadeonVII_Ruby_Qwen4_IQ3_XXS/bench/deep.py`: port <port>, MI50 hwmon by PCI, reuse via `ruby_prompt_tokens_reused_total`, sanity cap 512 for thinking)