# MI50 × Qwen4-35B-A3B UD-Q4_K_XL — MTP-only vs DFlash2, same-window A/B (server path)
**Date:** 2026-12-20 (evening) · **Card:** Instinct MI50 32 GB (gfx906, PCI 0000:10:00.0) — the serving card
**Engine:** ruby-gfx906 **v2.1.3** (`9271139`) `g9-server`, `--ctx 262144 --kv q8_0 --mtp auto --mmproj mmproj-BF16.gguf`, one slot, 127.0.0.1:<port>
**Model:** `Qwen4-35B-A3B-UD-Q4_K_XL` (shard 1) + MTP head `mtp-Qwen4-35B-A3B-1207-Q8_0.gguf` (915,170,816 B, depth 4 auto — the head file's 3 raised, gap 4, draft vocab 65536)
**Drafter (arm B only):** `dflash2-Qwen4-35B-A3B-Q8_0.gguf`, 0.28 GB on card, taps at layers 20/24/28/32/36, sha256 `1e439e77…704a` — the same file as the VII rounds and the morning server run
**Method:** the committed `../dflash2-2026-12-20/dflash_deep.py` harness verbatim (sha-verified identical to the repo copy) — metrics-delta rates from the engine's own counters, greedy `temperature 0`, thinking on at template default, `requests_delta` recorded per stage. Swap script `run.sh` (= `~/ai/FITQ/scripts/mi50_mtp_ab.sh`).

This is the experiment the morning round could not run: a **same-window, same-method MTP-only arm** on the live server path. The morning's DFlash2 numbers had no MTP-only control on the same prompts (getting one needed a restart that drops the serving session; the user authorized the window). Actual downtime: **2 min 26 s** (12:31:19 → 12:33:45 — model warm in page cache, ~15 s loads); the full stack (engine + UI :<port> + LAN :<port> + pidfile) was restored via the user's own launcher and verified healthy.

## 0. Provenance & safety notes
- The swap script carries an EXIT trap that restores the dflash stack via the original launcher if anything fails; engines are `setsid`'d so they outlive the script either way. The live engine's cmdline was snapshotted and verified (`pre/engine-cmdline.txt`: `--dflash` + `--mtp auto` present) before anything was touched; the pre-run `/metrics`, `/health`, VRAM and filtered environ are in `pre/`.
- Both arms ran the identical battery back-to-back: sanity (17×23 → 391, PASS both), the five FITQ workloads at 512 tokens, and the ladder (short/2k6/6k5/26k, `--max-prompt 27000`). Every stage: `requests_delta == 1`, `cache_n == 0` (no prefix-cache inflation), `finish_reason == length` on the workloads (the 512 cap binds — 4 of 5 replies are still in `reasoning_content` at the cap; json reached content, 971 chars).
- Arm A = `--mtp auto` only (the 12-19 config). Arm B = `--mtp auto --dflash` (the live config, DraftSwitch on, `G9_DFLASH_SWITCH` default 1). A pure-drafter arm (switch off) was **not** measured — the operationally relevant question is what adding the drafter to the live config buys.
- Telemetry: MI50 hwmon junction/PPT/VRAM @ 5 s → `telemetry.csv` (54 samples, 265 s window).

## 1. Headline — the drafter adds ~nothing end-to-end

| workload | prompt tok | MTP-only | + DFlash2 | Δ | MTP acc/cyc | DFlash2 acc/cyc | content chars |
|---|--:|--:|--:|--:|--:|--:|--:|
| chat prose (Kyoto) | 106 | **159.6** | 155.6 | −2.5% | 0.88 | 0.87 | 0 |
| code refactor | 416 | **200.8** | 198.0 | −1.4% | 1.63 | 1.65 | 0 |
| code edit (Flask→FastAPI) | 314 | **194.1** | 193.1 | −0.5% | 1.50 | 1.74 | 0 |
| JSON structured | 118 | 224.7 | **225.1** | +0.2% | 2.48 | 3.25 | 971 |
| math word problem | 137 | 191.2 | **198.0** | +3.6% | 1.48 | 2.25 | 0 |

tok/s, n=512, greedy, server path, metrics-delta. Range across all five: **−2.5% … +3.6%** — the two arms are within noise of each other everywhere.

**This settles the question the VII rounds left open.** On the Radeon VII + IQ3_XXS (g9-gen, depth-1 head, no switch), DFlash2 beat its MTP baseline by +15…+48%. On the MI50 + UD-Q4_K_XL (server, depth-4 head, DraftSwitch), the same drafter file moves end-to-end decode by ~0. The difference is the baseline, not the card or the quant:

- The MI50's MTP head is a **separate depth-4 Q8_0 file** (not the VII's built-in depth-1 head) and it is productive: 1+accepted = **2.48–3.48 tokens/cycle** on these workloads, vs the VII's depth-1 cap of 1.66–1.96 on every workload.
- The DraftSwitch is visibly doing its job: on chat/code the blended acceptance is identical to MTP-only (0.87 vs 0.88, 1.65 vs 1.63 — the switch stays on MTP, the drafter cannot beat it on free prose or ordinary code); on edit/json/math the switch picks DFlash2 cycles and acceptance rises (+16%, +31%, +52% more accepted drafts/cycle).
- **But more accepted drafts ≠ faster decode.** The DFlash2 cycle is more expensive (a draft pass plus a wider verify), so the extra acceptance converts to at most +3.6% wall-clock (math: +52% acceptance → +3.6%; json: +31% → +0.2%). The VII's dramatic deltas existed because its depth-1 head left 7-wide drafting real headroom to convert; here the head is already at the balance point.

## 2. Prefill — tap-feed cost confirmed, same window

| prompt (actual tok) | MTP-only | + DFlash2 | tap-feed cost |
|---|--:|--:|--:|
| 79 (short) | 640.1 | 636.5 | −0.6% |
| 2,529 | 1,297.6 | 1,265.1 | −2.5% |
| 6,279 | 1,356.0 | 1,340.1 | −1.2% |
| 25,029 | 1,374.2 | 1,368.9 | −0.4% |

Consistent with the morning's −2.6% at 2.6k (different day, same order). Workload prefills likewise −0.1…−2.4%. Ladder decode (128 tok on repetitive prompts, low acceptance in both arms): 182.9–186.8 MTP-only vs 155.8–182.9 DFlash2 — the drafter is slightly *slower* where acceptance is low (−0.9…−3.6% at 6.5k/26k), as expected when the wider verify buys nothing.

## 3. Cross-arm parity — 5/5 byte-identical
Content **and** `reasoning_content` match byte-for-byte between the MTP-only and DFlash2 arms on all five workloads (`wl-mtp/resp-wl-*.json` vs `wl-dfl/resp-wl-*.json`). The drafter + DraftSwitch cannot change output on the server path — the stronger form of the parity result the morning showed within one arm.

## 4. Reproducibility vs the morning DFlash2 run
chat 155.0→155.6 (+0.4%), code 196.4→198.0 (+0.8%), edit 187.1→193.1 (+3.2%), json 228.3→225.1 (−1.4%), math 195.8→198.0 (+1.1%). Within ±3.2% across two sessions; the DFlash2 arm reproduces, the MTP-only arm is new.

**Correction to the morning's framing:** the morning report's "free upgrade (JSON +47% over prose decode)" compared a JSON *workload* against a prose *sustain* baseline — different populations. Same-prompt, same-window: MTP-only reaches JSON **224.7** tok/s on its own. The drafter is indeed free (bit-exact, no regression beyond noise, 0.3 GB VRAM), but on this config it is also nearly valueless.

## 5. Thermals, VRAM, stack restore
- Telemetry (265 s window, duty-cycled by the short loads): junction max **75 °C**, power avg 66 W / max 219 W, VRAM max 29.0 GiB. Far cooler than the morning's sustained run (86 °C / 162 W) — expected for a 2.5-minute window.
- VRAM: MTP arm fit line 30.6 of 34.3 GB, DFlash2 arm 30.9 (drafter + rings/taps ≈ +0.3–0.9 GB); restored stack idles at 31,087,357,952 B = the morning's 28.95 GiB, unchanged.
- Restore verified: engine healthy, alias listed, :<port> + :<port> listening, pidfile rewritten (81818/81819/81823). The engine console is now persisted (`restored-stack-console.log`) instead of going to a terminal scrollback.

## 6. Caveats & not measured
- **Single pass per arm.** ±3% is noise territory; the conclusion rests on the pattern (5 workloads + 4 ladder rungs, every |Δ| ≤ 3.6%), not any single cell.
- **chat −2.5% is consistent across two days** (morning 155.0, today 155.6, vs MTP-only 159.6). Small but repeatable; hypothesis — switch probe overhead or tap-read cost even when MTP wins — unconfirmed. Would need repeats to settle.
- **Population:** 4 of 5 workloads measured reasoning tokens (the 512 cap binds before content); the VII rounds measured answer tokens. Both are the model's own greedy continuation, but they are not the same token population.
- **The VII's depth-4 MTP-only baseline is still unmeasured** — the decisive cross-card control. If the VII with the depth-4 head also neutralizes DFlash2's +15…+48%, the story is fully "head strength, not card or quant." (Fit question open: the VII's MTP1 arm used 15.9 of 17.2 GB; the 0.92 GB Q8_0 head file may or may not fit at ctx 4096.)
- Pure-DFlash2 (switch off) and mtp0 (no head) server arms remain unmeasured on this card, as in the 12-19 round.

## 7. Verdict
**The DFlash2 stack stays (it is free and bit-exact), but expectations correct: on the MI50 + UD-Q4_K_XL + depth-4 head config it is a ~0–4% feature, not a +30% feature.** The +30%-class gains in this project's history belong to the MTP head itself; the drafter only pays where the head is weak or absent — which is exactly the VII + IQ3_XXS + depth-1 case where it measured +15…+48%. "DFlash2 is far more productive on the 16 GB card" is refuted: the 16 GB gains are real but baseline-specific, and the 32 GB card shows the same drafter file doing ~nothing against a proper head.

## Artifacts
- `run.sh` — the swap script (guards, traps, restore); `console.log` — the full run transcript
- `wl-mtp/`, `wl-dfl/` — per-workload response JSON (metrics delta + timings + full message incl. reasoning) + `workloads.json`
- `lad-mtp/`, `lad-dfl/` — ladder stage JSONs; `sanity-mtp.json`, `sanity-dfl.json`
- `mtp-server.log`, `dfl-server.log`, `restored-stack-console.log` — engine fit lines for both arms + the restore
- `pre/` — live-engine snapshot before the swap (cmdline, filtered environ, metrics, health, VRAM, procs)
- `telemetry.csv` + `tel.py` — MI50 junction/power/VRAM @ 5 s
- Harness: `../dflash2-2026-12-20/dflash_deep.py` (committed, sha-verified identical to the copy used)