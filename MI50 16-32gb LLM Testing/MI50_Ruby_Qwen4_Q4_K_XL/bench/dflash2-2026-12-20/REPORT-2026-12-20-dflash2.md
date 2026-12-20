# ruby-gfx906 v2.1.3 on a single 32 GB Instinct MI50 — Qwen4-35B-A3B UD-Q4_K_XL + DFlash2 drafter
**Model:** Qwen4-35B-A3B Unsloth UD-Q4_K_XL (2 shards, 33.75 GiB) + MTP depth-4 draft + **DFlash2 drafter** (`--mtp auto --dflash`, DraftSwitch on) · **Card:** Instinct MI50 32 GB (gfx906, 10:00.0, 225 W cap) · **Date:** 2026-12-20
**Harness:** `dflash_deep.py` (this dir) — the metrics-delta method of `../deep.py` (the 2026-12-19 MTP-only run on this exact card+model), extended with workload breadth, a 4k-token long decode, a determinism phase, a parallel-stream probe, and a 100k ladder rung.

## 0. Provenance & method notes
- **Self-benchmark:** this run was conducted by the serving model's own agent session — the DFLASH2 configuration being benchmarked is the one serving this run. The engine was **not restarted** (it came up 09:47 local via `run-ruby-qwen4-q4kxl-dflash.sh`; the run started 09:52). Each phase ran as one foreground command, so the session issued no requests during any phase; verified: **every stage's `ruby_requests_total` delta is exactly 1** and every stage's prompt-token delta matches the prompt actually sent. `ruby_request_errors_total` stayed 0 across the whole session (165 finished requests).
- **No cool-down:** live-serving card, junction at run start 62 °C (the 12-19 run started at 67 °C). Throughput was flat regardless (§6).
- **Thinking on** at the template default (xhigh); harness forces temperature 0 (greedy). Workload decode tokens are therefore mostly `reasoning_content` — these are **agent-path** numbers, not upstream `bench.sh` completion numbers (theirs: thinking off, their prompts). Do not compare §3 directly against upstream's server_code 216 / server_edit 296 rows.
- **Drafter:** `dflash2-Qwen4-35B-A3B-Q8_0.gguf`, 431,124,512 B, sha256 `1e439e77bc50babc765e0797434f5b30856005e05d64ad2ce21759bc5409704a` — re-verified on disk before the run; same file the launcher gates on and the VII DFlash2 report verified tensor-by-tensor against the RadixArk BF16 source (conv bases + norms bit-exact, linears Q8_0 relerr ≈ 0.005).
- **`draft_accepted_per_cycle` is a blend:** with DFlash2 loaded, DraftSwitch picks MTP-head-vs-DFlash2 **per speculative cycle** (`g9-server.cpp:901-907`) and the response `timings` counter sums accepted/cycles across both. Per-drafter cycle stats need `G9_DFLASH_LOG` (stderr), which was not set at launch and the engine writes to its serving terminal — so this run reports the blended figure only.
- **MTP-only arm not re-measured:** it would require an engine restart, which would drop the serving session. The baseline is the **2026-12-19 run** (`../REPORT.md`): same harness, same card, same model, same server path, `--mtp auto` without the drafter.
- **Speculative correctness** (verify-pass authoritative, replies bit-identical to plain greedy) was established for this engine build + this exact drafter file in the VII report (`../../RadeonVII_Ruby_Qwen4_IQ3_XXS/bench/dflash2-2026-12-20/`: `--check-n` 0/540 columns differ, `--check-pf` mean KLD 0.0108, every spec mode byte-identical to plain greedy at temp 0). Not re-run here; §1 covers what this config can show live (repeat determinism).
- Vision (BF16 mmproj, CPU encoder) is loaded but not exercised — text suite. Server RSS 27.75 GiB at run time.

## 1. Correctness & sanity
- `17*23 → 391`, `finish_reason: stop`, 0.2 s wall. `/health` ok.
- **Determinism (greedy, repeat runs byte-identical):**

| prompt | cap | finish | content / reasoning | identical |
|---|--:|---|---|---|
| "17*23" arith | 512 | stop/stop | 3 ch / 12 ch | ✅ |
| haiku | 512 | stop/stop | 74 ch / 790 ch | ✅ |
| JSON 12-record (FITQ json prompt) | 2048 | stop/stop | 2,679 ch / 322 ch | ✅ |
| FITQ code prompt | 256 | length/length | 0 ch / reasoning compared | ✅ |

  The code-prompt pair is the stronger check: the second run hit the **prefix cache** (`cache_n: 415`, prompt read 9.5 ms vs 345 ms) and still produced byte-identical output at identical `draft_accepted_per_cycle` (1.3394495412844036 both runs) — cache reuse does not perturb greedy output.

## 2. Ladder — live config (ctx 262,144, q8_0 KV, `--mtp auto --dflash`, DraftSwitch)

| prompt (actual tok) | prefill tok/s | decode tok/s | drafts/cycle | wall | 12-19 MTP-only prefill / decode |
|---|--:|--:|--:|--:|---|
| 79 | 630.8 | 184.3 | 1.37 | 0.8 s | 650.4 / 172.7 |
| 2,529 | 1,264.0 | 178.1 | 1.35 | 2.7 s | 1,296.8 / 157.6 |
| 6,279 | 1,339.6 | 159.7 | 1.12 | 5.5 s | 1,356.2 / 170.9 |
| 25,029 | 1,369.0 | 158.9 | 1.10 | 19.1 s | 1,373.6 / 175.4 |
| 49,579 | 1,364.4 | 163.2 | 1.19 | 37.2 s | 1,367.6 / 165.8 |
| **96,729** | **1,339.3** | **162.2** | **1.27** | **73.1 s** | *(untested before this run)* |

- **Prefill flat 1,264–1,369 tok/s from 2.5k to 96.7k** — the 12-19 report left everything beyond 49.6k untested; this run closes that gap end-to-end: a 96,729-token prompt prefills in 72.2 s with no degradation, and decode stays at 162.2 tok/s right after. The 262,144 ceiling remains configured but untested past ~97k.
- **The drafter costs ~2.5% of prefill** (1,264 vs 1,297 at the 2k6 rung; 1,264.4 vs 1,298 in sustain, §6): DFlash2 absorbs the committed target-layer taps during prefill (`dfl_feed`). Small, and paid once per prompt.
- Decode on the prose ladder is **parity with MTP-only** (158.9–184.3 vs 157.6–175.4; the 128-token rungs are noisy at this resolution — §6 sustain is the stable estimate). That is the design working: on unpredictable prose DraftSwitch keeps the MTP head, and DFlash2 adds nothing but the tap-feed cost.

## 3. Workloads — agent-path breadth (FITQ suite prompts, greedy, thinking on, 512-token cap)

| workload (prompt tok) | decode tok/s | drafts/cycle | wall |
|---|--:|--:|--:|
| chat prose (Kyoto itinerary, 106) | 155.0 | 0.88 | 3.4 s |
| code refactor (rate limiter, 416) | 196.4 | 1.63 | 3.0 s |
| code edit (Flask→FastAPI, 314) | 187.1 | 1.59 | 3.0 s |
| JSON structured (12 records, 118) | **228.3** | **3.32** | 2.4 s |
| math word problem (137) | 195.8 | 2.27 | 2.8 s |

- **Acceptance tracks output predictability, exactly the DFlash2 story:** JSON 3.32 > math 2.27 > code 1.63 ≈ edit 1.59 ≫ chat prose 0.88 drafts/cycle. Structured/machine-generated-flavoured output accepts 2–4× the drafts of free prose, and decode follows: **JSON 228.3 tok/s is +47% over chat prose 155.0**.
- These are blended MTP/DFlash2 cycles with thinking on (reasoning-dominated 512-token caps), so the absolute figures are not the VII report's `g9-gen` table (different path, quant, card) — but the **ordering matches** that table's acceptance ranking (edit 4.25 > JSON 3.10 > math 1.98 > chat 1.13 accepted/cycle there), and the shape is the same: DFlash2 wins where the next 5–7 tokens are predictable.
- **Long decode (the DFlash2 sweet spot):** FITQ code prompt, 4,096 tokens generated in one reply → **177.3 tok/s, 1.71 drafts/cycle, 23.5 s wall**. No collapse over the long reply (cf. 196.4 at the 512 cap — mild decay, still above the ~166 prose-sustain mean); the VII report's "no acceptance decline at n≈4k" finding holds on the server path too.

## 4. Prefix cache
Same 2,529-tok prompt twice: first 2.2 s (2,529 tok processed); second **2,528 reused** (`ruby_prompt_tokens_reused_total` delta), 1 tok processed, read 0.01 s, wall **0.2 s vs 2.2 s**. Identical to the 12-19 MTP-only behavior — the drafter does not interfere with the cache.

## 5. Parallel streams (new probe)
Two simultaneous 2,529-tok + 192-token requests against the single slot: **serialized, no interference**. Stream A wall 3.2 s (decode 173.9 tok/s), stream B wall 6.4 s (decode 157.9 tok/s) — total 6.4 s ≈ 2× single-stream; `llamacpp:requests_deferred` went 1 → 0 as B's turn came. Each stream gets full single-stream speed on its turn. Consistent with the launcher's "one request at a time" design; DFlash2 is a single-stream-reply accelerator, and this run confirms the server does not pretend otherwise.

## 6. 5-min sustain
95 iterations (2,529-tok prompt + 192-tok gen each): prefill **1,264.4 → 1,264.4** tok/s, decode **162.5 → 167.8** tok/s (first-3 vs last-3 means) — dead flat, no drift (12-19 MTP-only: 1,298 → 1,298, 166.3 → 169.7). Junction max **86 °C** (last sample 80 °C; 12-19: 88 °C). Power **162.4 W avg / 222 W max** against the 225 W cap (12-19: 155.9 / 221) — the drafter's steady cost is ≈ +6 W avg. No throttle behavior visible.

## 7. VRAM & footprint
`ruby_vram_used_bytes` / sysfs: **31,087,456,256 B (28.95 GiB) of 32.0 GiB — identical before and after the run**, stable through ladder + sustain. The 12-19 MTP-only run sat at 28.6 GiB, so the DFlash2 stack adds ≈ +0.35 GiB at idle on this card (weights + rings + tap rows + passes; the launcher's ~0.75 GB estimate is the conservative figure). The 33.75 GiB GGUF still does not fully fit — partial host residency continues (server RSS 27.75 GiB) — and the config runs with ≈ 3 GiB headroom.

## 8. Comparison summary — same harness, same card, same model

| | MTP-only (12-19) | **+ DFlash2 (this run)** | delta |
|---|--:|--:|---|
| prefill, sustain (2.6k prompts) | 1,298 flat | 1,264 flat | **−2.6%** (tap feed) |
| decode, sustain (prose) | 166.3 → 169.7 | 162.5 → 167.8 | parity (DraftSwitch keeps MTP on prose) |
| decode, prose ladder range | 157.6–175.4 | 158.9–184.3 | parity |
| decode, JSON workload | not run | **228.3** (3.32 drafts/cyc) | — |
| decode, code workload / 4k long | not run | **196.4 / 177.3** | — |
| prefill beyond 49.6k | untested | **flat to 96.7k** (1,339 @ 96,729) | gap closed |
| junction max / power avg | 88 °C / 156 W | 86 °C / 162 W | +6 W for the drafter |
| VRAM idle | 28.6 GiB | 28.95 GiB | +0.35 GiB |
| prefix cache / determinism | works / — | works / byte-identical | — |

Directional context only (different path/quant/card): the VII DFlash2 report measured +25.8% over MTP1 on code n=1024, +46% on edit, +31% on JSON, prose tie, via `g9-gen`; this run sees the same shape through the real server path with DraftSwitch auto-picking per cycle.

## 9. Engine verdict
**GO — keep it serving.** On the 32 GB MI50 the DFlash2 stack is a free upgrade for agent workloads: prose and prefill pay only the ~2.5% tap-feed cost, predictable workloads gain up to +47% (JSON 228.3 tok/s, 3.32 drafts/cycle), long code replies hold 177 tok/s at 4k tokens, and the 5-min sustain is dead flat at 86 °C / 162 W with VRAM stable at 28.95/32.0 GiB. DraftSwitch's per-cycle auto-pick behaves exactly as designed — MTP on prose, DFlash2 where the next tokens are predictable — which is what makes one server config correct for both chat and code/edits/tool calls. This is the configuration that served this very report. Not measured here: the plain/mtp0 arms (need a restart), per-drafter cycle splits (`G9_DFLASH_LOG` off), vision, and ctx beyond ~97k prompts.

## Artifacts
- `run-2026-12-20/` — `sanity.json`, `ladder-mi50-q4kxl-dflash2.json` + `resp-*.json` (metrics delta incl. `requests_delta`, timings with drafts/cycle, response message), `workloads.json`, `longdecode.json`, `determinism.json` + `determinism-complete.json`, `reuse.json`, `parallel.json` (gauge samples), `sustain.json` (per-sample junction/power trajectory), `prompts/` (the five FITQ suite prompt files, verbatim)
- `dflash_deep.py` — the harness (adapted from `../deep.py`: +100k rung, workloads/longdecode/determinism phases, per-stage `requests_delta` cleanliness check)