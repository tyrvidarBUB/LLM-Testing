# Radeon VII × Qwen4-35B-A3B IQ3_XXS × DFlash2 — deep re-run (three-way, full sweep)
**Date:** 2026-12-20 (evening) · **Card:** Radeon VII (gfx906, PCI 0000:08:00.0, 17,163,091,968 B, cap 250 W, idle 22 °C / 21 MB VRAM at start)
**Engine:** ruby-gfx906 **v2.1.3** (`9271139`), workspace copy `~/ai/FITQ/engines/ruby-fitq/build-v213/bin/g9-gen` · **Model:** copy `…IQ3_XXS-00001-of-00002.gguf` (15,537,914,144 B) + ngram shard (host mmap)
**Drafter:** `dflash2-foobarbif-q80.gguf`, 431,124,512 B, sha256 `1e439e77bc50babc765e0797434f5b30856005e05d64ad2ce21759bc5409704a` — **the same file the MI50 server run uses** (re-verified on disk before the run)
**Tool:** `g9-gen` offline greedy (`--temp 0`, `G9_PCHUNK=1024`) · **Suite:** `run.sh` (= `scripts/suite3.sh`), parsed by `parse_s3.py` → `summary.json`

This is the thorough re-measurement of the morning's `../dflash2-2026-12-20/` round, extended to mirror the MI50 deep round (`../../../MI50_Ruby_Qwen4_Q4_K_XL/bench/dflash2-2026-12-20/`): same-session three-way across **all five** workloads, prefill/decode ladder with the tap-feed cost isolated, long decode, determinism, a full width-1–7 sweep plus the lookup knob, a 5-min sustain loop, and suite-wide telemetry.

## 0. Provenance & method notes
- Conducted by the serving model's own agent session (the MI50 DFlash2 stack serves it); the VII is a separate card — no interference, and the serving engine was not touched. The suite carries a hard guard: it runs only on the KFD node with device_id **26287** (Radeon VII, PCI 08:00.0) and refuses if that card's VRAM is not near-empty; the MI50 (26273) is never a candidate.
- **g9-gen path, not server:** `g9-server --dflash` does not fit 16 GB (morning report: MTP head + drafter = 18.0 GB vs 17.1 free; DraftSwitch lives in the MTP cycle, so `--mtp` cannot be dropped). `g9-gen --dflash` runs DFlash2 **unconditionally** — no DraftSwitch — so every DFlash2 arm below is pure-drafter, and the MTP1 arm is pure-head. That is the cleanest A/B/C this setup can produce.
- Greedy (`--temp 0`) everywhere; spec modes ignore temp anyway (morning finding). No cool-down needed — the card was idle at 22 °C; the suite ran 19 min continuous (11:49–12:08).
- Workload prompts: the five FITQ suite files verbatim (`prompts/`). Ladder prompts: synthetic repetitive prose (unique leading numbers 800001–800004) — see §3 for why their decode numbers are an acceptance ceiling, not a workload figure.
- Telemetry: sysfs hwmon (junction / PPT / VRAM) every 5 s, whole suite → `telemetry.csv` (229 samples).

## 1. Correctness & sanity — all gates pass, identical to the morning
- `--check-n`: **0 of 540 columns differ** from `decode()` (max |diff| 0) → PASS.
- `--check-pf`: 394 positions, mean KLD **0.010831**, max 0.401988, same top 95.4 % → PASS.
- **Parity 10/10:** MTP1 and DFlash2 replies are byte-identical to the plain greedy baseline on **all five workloads** at n=1024 (`parity-workloads.txt`). The verifier is authoritative; the drafter cannot change output.
- **Determinism 3/3:** plain, MTP1 and DFlash2 each produce byte-identical repeats (n=256).
- **Cross-ctx identity:** `long-dfl` (ctx 8192) and `steady16k` (ctx 32768) outputs are byte-identical — same greedy reply at two context allocations.

## 2. Workloads — same-session three-way (n=1024, ctx 4096, greedy)

| workload | plain | MTP1 | **DFlash2** | dfl/plain | dfl/MTP1 | dfl accepted (drafted)/cyc | MTP1 acc / tok-per-cyc |
|---|--:|--:|--:|--:|--:|--:|--:|
| chat prose (Kyoto) | 95.2 | 116.5 | 113.8 | 1.20× | **−2.3%** | 1.12 (2.24) | 65.9% / 1.66 |
| code refactor | 92.9 | 130.9 | **167.4** | 1.80× | **+27.9%** | 2.86 (4.00) | 88.6% / 1.89 |
| code edit (Flask→FastAPI, 315 tok) | 93.2 | 137.0 | **203.5** | 2.18× | **+48.5%** | 4.25 (5.30) | 95.7% / 1.96 |
| JSON structured | 93.8 | 133.8 | **177.2** | 1.89× | **+32.4%** | 3.07 (4.00) | 91.4% / 1.91 |
| math word problem | 93.1 | 126.0 | **145.0** | 1.56× | **+15.1%** | 2.01 (3.06) | 80.6% / 1.81 |

- **The MTP1 baseline is the story.** Its acceptance *percentages* look great (65.9–95.7%), but the depth-1 head converts them into only **1.66–1.96 tokens per cycle on every workload**. DFlash2 drafts 2.2–5.3 and accepts 1.1–4.3 — on predictable output (edit 4.25, JSON 3.07, code 2.86) that is 1.5–2.2× the tokens per cycle, which is exactly the +15…+48% above. On free prose (chat) DFlash2's 1.12 accepted/cyc loses to MTP1's 1.66 tok/cyc (−2.3%) — which is why the server's DraftSwitch exists; on `g9-gen` there is no switch, so the prose arm pays the difference honestly.
- **Reproduces the morning within ±1.2%** (see §7) — same drafter, same engine, same prompts, different session and a warmer card.
- Draft/verify cost per cycle: draft ~2.5 ms, verify 16.2–23.3 ms (verify grows with accepted width, as `dfl_ctl.h` models).

## 3. Ladder — prefill scaling and the tap-feed cost (n=1024, ctx 32768)

| prompt (actual tok) | plain prefill | DFlash2 prefill | tap-feed cost | plain decode | DFlash2 decode | dfl accepted/cyc |
|---|--:|--:|--:|--:|--:|--:|
| 2,507 | 640.5 | 607.5 | −5.2% (0.22 s) | 89.3 | 240.1 | 6.30 |
| 6,257 | 816.4 | 797.4 | −2.3% (0.19 s) | 88.9 | 238.1 | 6.10 |
| 12,507 | 891.8 | 884.4 | −0.8% (0.12 s) | 88.8 | 231.8 | 5.78 |
| 25,007 | 944.3 | 938.6 | −0.6% (0.16 s) | 88.0 | 233.7 | 5.95 |

- **Tap-feed cost is a near-constant ~0.12–0.22 s per prefill** (absorbing the committed taps at layers 20/24/28/32/36), i.e. 5.2% at 2.5k shrinking to 0.6% at 25k. The MI50 server path showed −2.6% at 2.6k; different prefill machinery, same order of absolute cost.
- **The DFlash2 decode column here is an acceptance ceiling, not a workload figure:** the synthetic prompt is one paragraph repeated, so the greedy continuation keeps repeating it and the drafter accepts **5.8–6.3 of 7** drafts per cycle → 231–240 tok/s. Read it as "when the next 7 tokens are near-certain, DFlash2 nearly saturates the 8-row block." Real workloads are §2.
- Prefill rises with prompt size (640 → 944 tok/s; chunk amortization at `G9_PCHUNK=1024`); plain decode pays a small ctx-depth cost (88–89 at ctx 32768 vs 93–95 at ctx 4096).

## 4. Long decode & steady state
- **n=4073 (natural end of the code reply), ctx 8192:** plain **90.7** / MTP1 **129.7** / DFlash2 **172.5** tok/s — DFlash2 **+33.0%** over MTP1, 1.90× plain. Morning: 89.4 / 128.8 / 170.8.
- **The n=16384 "steady" run never reached its cap:** the model ends the code reply at 4,073 tokens (greedy, same as the long run — outputs byte-identical across ctx 8192/32768), 172.8 tok/s. A 16k+ single-reply steady state is therefore **not measured on this card** (the prompt's natural end is 4k); the decay question is answered by the sustain loop below instead.

## 5. Width & knob sweep (code, n=256, ctx 4096)

| knob | tok/s | drafted/cyc | accepted/cyc | cycles |
|---|--:|--:|--:|--:|
| `G9_DFLASH_W=1` | 107.1 | 1.00 | 0.68 | 152 |
| `G9_DFLASH_W=2` | **114.0** | 2.00 | 1.10 | 122 |
| `G9_DFLASH_W=3` | 112.7 | 3.00 | 1.29 | 112 |
| `G9_DFLASH_W=4` | 105.7 | 4.00 | 1.39 | 107 |
| `G9_DFLASH_W=5` | 97.2 | 5.00 | 1.42 | 106 |
| `G9_DFLASH_W=6` | 85.1 | 6.00 | 1.44 | 105 |
| `G9_DFLASH_W=7` | 83.3 | 7.00 | 1.49 | 103 |
| **adaptive (default)** | **123.5** | 2.57 | 1.37 | 108 |
| adaptive + `G9_DFLASH_LOOKUP=0` | 123.9 | 2.58 | 1.37 | 108 |

- **Adaptive beats every fixed width** (123.5 vs best-fixed 114.0 at W=2) — the confidence-calibrated controller in `dfl_ctl.h` lands near the optimum by itself, now confirmed across the full 1–7 sweep (morning had 1/2/3/5/7).
- Width saturates: W=7 accepts 1.49/cyc vs W=2's 1.10, but verify cost (~7.7 ms base + ~2.1 ms/column) eats the gain — tok/s falls monotonically past W=3.
- **New: `G9_DFLASH_LOOKUP=0` is neutral** (123.9 vs 123.5, within noise) — the prompt-lookup drafts riding the drafter's start contribute nothing measurable on this prompt. The morning didn't test this knob.

## 6. Sustain, thermals, VRAM
- **5-min sustain loop** (23 iterations, n=512 DFlash2 per fresh load): **139.0–140.3 tok/s, mean 139.8**, first-3 139.2 → last-3 140.2 — flat, no drift. **Acceptance 1.94 → 1.93 accepted/cyc** (drafted 3.26 → 3.22) — no decay across 23 consecutive replies. The n=512-per-load figure sits below the n=1024 workload number (167.4) because every iteration re-pays the first-cycle ring feed + block latency — consistent with the morning's "n≥1024 is representative."
- **Telemetry (229 samples, 19 min):** junction max **89 °C** (t+7.5 min, the ladder/long phase — the heaviest continuous stretch), power max **191 W**, suite avg 75 W, against the 250 W cap and ~110 °C throttle. The sustain window itself ran cool: ≤66 °C, 59 W avg (duty-cycled by the 5 s model load between iterations). Idle start 22 °C.
- **VRAM per mode:** plain 15.3 / MTP1 15.9 / **DFlash2 15.7** GB of 17.2 — the built-in MTP head is actually *heavier* on-card than the 0.28 GB drafter + its rings/taps. Morning measured the same 15.7.

## 7. Reproducibility vs the morning run (same day, same card, same files)

| metric | morning | re-run | Δ |
|---|--:|--:|--:|
| code DFlash2 (n=1024) | 168.7 | 167.4 | −0.8% |
| edit DFlash2 | 203.5 | 203.5 | 0.0% |
| JSON DFlash2 | 178.7 | 177.2 | −0.8% |
| math DFlash2 | 143.3 | 145.0 | +1.2% |
| chat DFlash2 | 113.5 | 113.8 | +0.3% |
| long-decode DFlash2 (n=4073) | 170.8 | 172.5 | +1.0% |
| code accepted/cyc | 2.85 | 2.86 | — |
| edit accepted/cyc | 4.25 | 4.25 | — |
| adaptive width (n=256) | 124.6 | 123.5 | −0.9% |
| MTP1 acceptance code / chat | 88.6% / 65.9% | 88.6% / 65.9% | identical |

Every headline number reproduces within ±1.2%; acceptance percentages match to the decimal. The setup is stable session-to-session.

## 8. Cross-card note — the quant question, with cleaner data
The MI50 deep round (UD-Q4_K_XL, server path, thinking on) could not measure a same-session MTP1-vs-DFlash2 delta; this run can, on IQ3_XXS. Both cards use the **same drafter file** (sha verified). The most comparable single workload is JSON structured output (mostly final-content tokens on both paths): MI50 accepted **3.32** drafts/cycle (blended MTP/DFlash2) vs this run's **3.07** (pure DFlash2) — the bigger quant did *not* degrade drafter acceptance. So the difference in "drama" between the two rounds is not the quant: it is (a) the weak MTP1 baseline here (1.66–1.96 tok/cyc — DFlash2's 7-wide drafting has real headroom to convert), (b) answer-token vs reasoning-token populations (this run measures final outputs; the MI50 agent path measures mostly `reasoning_content`), and (c) pure-drafter vs DraftSwitch-blended cycles. Predictability of the next 5–7 tokens remains the whole story on both cards.

## 9. Verdict
**GO — confirmed, now with the cleanest data on record.** Every morning finding reproduces within ±1.2%: DFlash2 beats MTP1 by +15…+48% on machine-flavoured workloads (edit +48.5%, JSON +32.4%, code +27.9%, math +15.1%), ties-or-slightly-loses on free prose (−2.3%, where the server's DraftSwitch would pick MTP anyway), is bit-exact (10/10 parity, gates PASS, determinism 3/3, cross-ctx identical), and runs thermally comfortable (89 °C peak vs 110 throttle, 191 W vs 250 W cap) at 15.7/17.2 GB. New this round: the tap-feed prefill cost is a near-constant 0.12–0.22 s (≤0.6% at 25k prompts); adaptive width is optimal across the full 1–7 sweep; `G9_DFLASH_LOOKUP=0` is neutral; acceptance shows no decay across 23 replies or at the 4,073-token natural end. Not measured: a 16k+ single reply (the prompt ends at 4k), server-mode DFlash2 (does not fit 16 GB — the MI50's job), and per-drafter cycle splits (n/a on `g9-gen`; no DraftSwitch).

## Artifacts
- `run.sh` — the exact suite (also `~/ai/FITQ/scripts/suite3.sh`); `parse_s3.py` → `summary.json` (all parsed numbers)
- `env.txt` (provenance snapshot), `telemetry.csv` (229 samples: junction/PPT/VRAM @ 5 s)
- `logs/` — every run's engine log + stdout: gates (`gate-check*`), workloads (`{chat,code,edit,json,math}-{plain,mtp1,dfl}`), ladder (`lad-*`), long (`long-*`), determinism (`det-*`), width/knobs (`wid-*`), steady (`steady16k`)
- `outputs/` — the 15 greedy n=1024 replies (parity evidence); `prompts/` — the 5 FITQ workload files + 4 ladder files
- `parity-workloads.txt`, `parity-det.txt`, `sustain.csv`, `sustain-acc.txt`, `sustain-last.log`