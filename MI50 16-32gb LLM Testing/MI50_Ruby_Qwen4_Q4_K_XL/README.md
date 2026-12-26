# Qwen4-35B-A3B UD-Q4_K_XL on one Instinct MI50 32 GB — benchmark

Ruby gfx906 v2.1.3 evaluation of Qwen4-35B-A3B Unsloth UD-Q4_K_XL on the 32 GB MI50:
prefill/decode ladder to 49.6k prompt tokens, prefix cache, 5-min sustained load,
thermals, and MTP depth-4 draft acceptance. Full write-up in `bench/REPORT.md`.

**Update 2026-12-26:** v2.2.0 server-probe round (prefill to 255k, decode at
~80-token and 16k context, TTFT) — `bench/REPORT-v2.2.0-2026-12-26.md`.

| | |
|---|---|
| Card | AMD Instinct MI50 32 GB, PCI `0000:10:00.0`, 34342961152 bytes VRAM, gfx906 |
| Power cap | 225 W, read and printed, never changed (sustained load: 156 W avg / 221 W max) |
| CPU | Xeon E5-2697 v4 |
| Ruby | v2.1.3, commit `9271139` (`build-v213/`, gfx906-only bundle) |
| ROCm | TheRock core-10.0 (`rocm-gfx906/`) |
| Model | `Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf` (24719106144 B) + `-00002-of-00002.gguf` (11520258240 B) = 33.75 GiB, Unsloth dynamic |
| MTP draft | `mtp-Qwen4-35B-A3B-1207-Q8_0.gguf`, 915170816 B, recorded depth 4 (`--mtp auto`) |
| Server | `g9-server --ctx 262144 --kv q8_0 --mtp auto --mmproj mmproj-BF16.gguf`, one slot, no API key, 127.0.0.1:<port> |
| VRAM at idle | 28.6/32.0 GiB used, stable across the run — the 33.75 GiB GGUF does not fully fit; the engine keeps part of the tensors host-resident |
| Date | 2026-12-19 |

The card was live-serving when this ran (the run was conducted by the serving
model's own agent session; the engine was not restarted). No cool-down — junction
at start 67 °C. Thinking on at the template default; harness forces greedy
(temperature 0). The mtp0 comparison arm is not measured (it would need an engine
restart). See `bench/REPORT.md` §0 for the full provenance notes.

## Protocol

Harness `bench/deep.py` (adapted from the Radeon VII IQ3_XXS report): non-streaming
greedy completions; prefill/decode tok/s read from the engine's own cumulative
`/metrics` counters around each request; every stage prompt carries a unique leading
number so the prompt-prefix cache cannot inflate a rate; actual token counts come
from the engine, never estimated. Junction/power sampled from sysfs hwmon during
the sustained run.

## Results

| prompt (actual tok) | prefill tok/s | decode tok/s | accepted drafts/cycle |
|---|--:|--:|--:|
| 79 | 650.4 | 172.7 | 1.02 |
| 2,529 | 1,296.8 | 157.6 | 0.97 |
| 6,279 | 1,356.2 | 170.9 | 1.15 |
| 25,029 | 1,373.6 | 175.4 | 1.29 |
| 49,579 | 1,367.6 | 165.8 | 1.17 |

- Prefill flat **1,297–1,374 tok/s from 2.5k to 49.6k**; the 79-token rung is
  fixed-overhead dominated. The 49.6k prompt prefills in 36.3 s.
- Decode **~160–177 tok/s** with thinking on (128-token ladder stages are noisy;
  the 97-iteration sustain mean is ≈167). MTP depth-4 accepts ~1.0–1.3
  drafts/cycle on these prompts.
- **Prefix cache:** the same 2,529-token prompt sent twice → `2528 reused`, read
  0.01 s, wall 0.2 s vs 2.1 s.
- **5-min sustained load:** 97 iterations, prefill 1,298 → 1,298, decode
  166.3 → 169.7 tok/s — dead flat. Junction max 88 °C. Power 156 W avg / 221 W max.
- **Sanity:** `17*23 → 391`, `finish_reason: stop`, 0.16 s.

## Comparison

**vs the upstream reference MI50** (G0ldd1/ruby-gfx906 `bench/results.csv`, v2.1.3
`9271139`, 2026-12-17, their card @ 190 W cap, cool ≤45 °C): server decode **158.8**
(thinking off) vs **~167** here (thinking on, 225 W cap) — parity-plus, directionally
the power headroom; their mtp0 128.6 and MTP-on 158.8–166.8 bracket the +25–30% MTP
gain this run's ~167 lands on; their pp512 1813.4 is the `g9-gen` pure-prefill tool
vs this run's server path (1,297–1,374) — measurement path, not card. Full table in
`bench/REPORT.md` §6.

Same harness, same engine build as the 2026-12-18 Radeon VII IQ3_XXS report:
prefill ~1.9× (1,297–1,374 vs 697–716), decode ~1.85× (157.6–175.4 vs 85.3–96.0),
same flat-sustain shape, cooler (88 vs 95 °C junction max). Different quant and
card — the ratio mixes both. Against the 2026-12-14 two-card MI25 run of the same
UD-Q4_K_XL (different harness): one MI50 leads on decode (157–175 vs 124–126 mtp1)
and prefill at 2.5k+ (1,297+ vs ~856 @ pp512).

## Engine verdict

ruby-gfx906 v2.1.3 on a 32 GB MI50 with UD-Q4_K_XL + MTP depth-4 is the strongest
Qwen4-35B-A3B setup on this box: flat ~1,300 tok/s prefill to 49.6k, ~167 tok/s
decode with thinking on, working prefix cache, dead-flat sustain, thermally
comfortable (≤88 °C, 156 W of 225 W). Not measured: the mtp0 baseline and prompts
beyond 49.6k (the 262,144 ceiling is configured, untested end-to-end here).

## DFlash2 follow-up (2026-12-20)

The same card+model now serves with the DFlash2 drafter added (`--mtp auto --dflash`,
DraftSwitch per cycle). Full write-up in `bench/dflash2-2026-12-20/REPORT-2026-12-20-dflash2.md`;
harness `bench/dflash2-2026-12-20/dflash_deep.py`, artifacts in `bench/dflash2-2026-12-20/run-2026-12-20/`.

| | MTP-only (12-19) | + DFlash2 (12-20) |
|---|--:|--:|
| prefill, sustain | 1,298 flat | 1,264 flat (−2.6%, tap feed) |
| decode, sustain (prose) | ≈167 | ≈166 (parity — DraftSwitch keeps MTP on prose) |
| decode, JSON / code / 4k-code | not run | **228.3 / 196.4 / 177.3** tok/s |
| prefill beyond 49.6k | untested | flat to 96.7k (1,339 @ 96,729 tok) |
| junction max / power avg / VRAM idle | 88 °C / 156 W / 28.6 GiB | 86 °C / 162 W / 28.95 GiB |

Determinism byte-identical across repeats (incl. a prefix-cache-hit repeat), prefix cache
unchanged, two parallel streams serialize cleanly on the single slot, 0 request errors.
Verdict: GO — the drafter is a free upgrade for agent workloads (JSON +47% over prose
decode, 3.32 drafts/cycle where output is predictable).

## MTP-only vs DFlash2 same-window A/B (2026-12-20, evening)

The morning round had no MTP-only control on the same prompts. This round took that
window — 2 min 26 s of downtime, stack restored via the original launcher — and ran both
arms back-to-back through the identical harness (metrics-delta, greedy, thinking on):

| workload | MTP-only | + DFlash2 | Δ | MTP acc/cyc | DFlash2 acc/cyc |
|---|--:|--:|--:|--:|--:|
| chat | 159.6 | 155.6 | −2.5% | 0.88 | 0.87 |
| code | 200.8 | 198.0 | −1.4% | 1.63 | 1.65 |
| edit | 194.1 | 193.1 | −0.5% | 1.50 | 1.74 |
| json | 224.7 | 225.1 | +0.2% | 2.48 | 3.25 |
| math | 191.2 | 198.0 | +3.6% | 1.48 | 2.25 |

**The drafter adds ~nothing end-to-end on this config.** The depth-4 head already converts
predictability into 2.5–3.5 tok/cycle; where the switch picks DFlash2 (edit/json/math)
acceptance rises +16…+52%/cycle, but the wider verify eats the gain (≤ +3.6% wall-clock).
Cross-arm parity 5/5 byte-identical (content + reasoning); tap-feed prefill cost −0.4…−2.5%
(confirms the morning). This corrects the morning's "free upgrade" framing, which compared
JSON workloads against prose sustain: MTP-only reaches JSON 224.7 tok/s on its own. The
VII's +15…+48% over MTP was real but baseline-specific (depth-1 head, no switch) — head
strength, not card or quant, decides what the drafter is worth. Full write-up in
`bench/mtp-ab-2026-12-20/`.

## Artifacts

`bench/` holds everything: `REPORT.md` (full write-up), `deep.py` (harness),
`run-2026-12-19/` (sanity, ladder + per-stage response JSON with timings, reuse,
sustain with per-sample thermal trajectory), `dflash2-2026-12-20/` (the DFlash2
round: report, harness, run artifacts, prompt files), and `mtp-ab-2026-12-20/`
(the same-window MTP-only-vs-DFlash2 A/B: report, swap script, both arms'
artifacts, pre-swap snapshot, telemetry).