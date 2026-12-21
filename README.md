# LLM-Testing

LLM testing and benchmarks, organized by GPU family. Each folder holds the
projects and benchmark runs for one card family.

## MI25 16gb (WX 9100 Flashed) LLM Testing — GFX900
Instinct MI25 / WX 9100-flashed (gfx900) builds and benchmarks.
- `MI25_Ruby_Qwen4_GFX900/` — Qwen4-35B-A3B UD-Q4_K_XL Ruby speed run on two MI25s @ 170 W
- `MI25_Inkling2_Mini_Build/` — Inkling 2 Mini SQv2-20 gfx900 build (2× MI25)
- `MI25_Bonsai_GFX900/` — gfx900 HIP build of Prism llama.cpp + Bonsai 2.5 27B on one MI25
- `MI25_Qwen3.8_Flash_Build/` — Qwen3.8 Flash Next IQ3_S build (2× MI25)

## MI50 16-32gb LLM Testing — GFX906
MI50 / Radeon VII (gfx906) builds and benchmarks.
- `MI50_Ruby_Qwen4_Q4_K_XL/` — Qwen4-35B-A3B UD-Q4_K_XL on one Instinct MI50 32GB: ruby-gfx906 v2.1.3, ctx 262,144 q8_0 KV, MTP depth-4 auto — flat ~1,300 tok/s prefill to 49.6k, ~167 tok/s decode with thinking on, prefix cache, 5-min sustain dead flat, ≤88 °C / 156 W avg. DFlash2 drafter follow-up (12-20): prose parity for −2.6% prefill, JSON 228 / code 196 / 4k-code 177 tok/s, prefill flat to 96.7k, 86 °C / 162 W — `bench/dflash2-2026-12-20/`. Same-window MTP-only-vs-DFlash2 A/B (12-20 eve): the drafter adds −2.5…+3.6% end-to-end — the depth-4 head is the workhorse, the VII's +15…+48% was baseline-specific; parity 5/5 byte-identical — `bench/mtp-ab-2026-12-20/`
- `Split_MI50_16_RadeonVII_Ruby_Qwen4_Q4_K_XL/` — Qwen4-35B-A3B UD-Q4_K_XL on the two 16 GB cards in a Ruby v2.2.0 **layer split** (`G9_SPLIT`, K=23: layers 0–22 MI50 16 GB, 23–39 + head Radeon VII), ctx 65536 q8_0 MTP depth-4: prefill 1949–2040 @4k / 2405 @16k vs the live 32 GB single card's 1310–1341 (**+49…+79 %**, grows with length), decode 168–171 vs 175.4 (−2.5…−4.2 %), fits with ~2.6–3 GiB headroom per card, smoke PASS; DFlash2 incompatible with the layer split — `bench/REPORT-2026-12-21-split.md` + `bench/run-2026-12-21/`
- `MI50_Strata_Qwen3.8_Flash_UD-IQ4_XS/` — Qwen3.8-Flash-Next Unsloth UD-IQ4_XS on one Instinct MI50 32GB on the Strata engine 0.1.72 (gfx906 build `d9b4e048`), measured by its own serving session: full standard protocol `strata-qwen38-thinking-v1-draft.1` **plus the optional concurrency stage** — 21/21 required, sanity 12/12, decode 53.8 / 55.3 / 55.5 tok/s (short / 4k / 16k), prefill 635.4 @4k and 783.9 @16k (16k prefills 23% cheaper per token, 71 ms spread over 20.9 s), TTFT 1.18 / 6.48 / 20.95 s, `cached_tokens` 0 on all 34 requests so the rates are cold-prefill, 5,998 of 9,089 MTP drafts accepted. Four clients on the single slot: 48.8 / 48.7 / 47.3 tok/s aggregate (88-90% of one stream) with TTFT 1.25–32.1 s — queueing, not parallel decode. Junction 95 °C, 166 W avg on a 225 W cap; reproduces the 2026-12-06 MI50 run within a few percent from a warm engine — `bench/2026-12-20-standard-instinct-mi50-32gb-f9b1d1dc/`
- `RadeonVII_Ruby_Qwen4_IQ3_XXS/` — Qwen4-35B-A3B GSQ-RCO IQ3_XXS deep evaluation on one Radeon VII: ruby-gfx906 v2.1.3 host-KV @ ctx 262,144 (flat ~700 tok/s prefill, 85–96 decode, prefix cache, 5-min sustain, thermals), in-VRAM/MTP1 comparison, MTP1 prefill-collapse root cause + `G9_PCHUNK=1024` fix, sweet-spot configs. DFlash2 drafter rounds (12-20): same-session three-way — DFlash2 beats MTP1 +15…+48% on code/edit/JSON/math (edit 203.5, code 167.4 tok/s), prose tie, bit-exact, reproduces within ±1.2% — `bench/dflash2-2026-12-20/` + `bench/dflash2-deep-2026-12-20/`. Head-depth test (12-20 late): the MI50's separate depth-4 head does not fit 16 GB (fit gate), so DFlash2 is drafter-only here; against the built-in head's strongest config (SpecCtl depth-2 + lookup) the margin shrinks to +8…+15% but is not neutralized — `bench/head-depth-2026-12-20/`
- `RadeonVII_Ruby_Inkling2_Mini/` — Inkling 2 Mini GSQ-RCO IQ3_S on one Radeon VII (Ruby gfx906): v2.1.0 speed test vs llama.cpp Vulkan (decode 77.5 / prefill 230.1), plus v2.1.2 stability & decline check — flat 256–258 prefill / 73.7–74.3 decode across ctx 4,096→73,728, no Qwen4-style collapse
- `RadeonVII-in-VRAM-QSA-prefill-anomaly.md` — draft issue: in-VRAM QSA prefill collapse at large ctx on gfx906 (Radeon VII); host-KV unaffected

---
Consolidated from separate per-project repos on 2026-12-17; the originals are archived.
