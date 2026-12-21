# Split MI50 16 GB + Radeon VII — Ruby Qwen4 UD-Q4_K_XL

Qwen4-35B-A3B UD-Q4_K_XL on the two 16 GB gfx906 cards in a Ruby **layer split**
(`G9_SPLIT`, K = 23 auto: layers 0–22 on the MI50 16 GB, layers 23–39 + head on the
Radeon VII), measured against the live single-card MI50 32 GB stack in the same
session.

- Engine: Ruby v2.2.0 (`9761cca`, built fresh from GitHub), ctx 65536/slot, q8_0 KV,
  MTP depth 4 auto, 1 slot. Engine `:<port>`, chat page `:<port>`.
- Headline: prefill **1949–2040 tok/s @4k, 2405 @16k** vs the 32 GB single card's
  1310–1341 (**+49…+79 %**, growing with prompt length); decode **168–171 tok/s**
  vs 175.4 (**−2.5…−4.2 %**, single-chat decode does not get faster on a split).
- Fits with ~2.6–3 GiB headroom per card (13756 + 13382 of 16368 MiB); smoke
  `17*23=391` PASS. DFlash2 is incompatible with the layer split (MTP-only here).

## Contents

- `bench/REPORT-2026-12-21-split.md` — full report: build, fit, harness, results,
  cross-references, caveats, verdict.
- `bench/run-2026-12-21/` — raw bench logs (split + 32 GB, 4k + 16k probes), the
  metrics-delta harness (`bench-ruby-split-q4kxl.py`), server fit/health/smoke log.

Run script: `~/ai/run-ruby-vii-mi50-16-qwen4-q4kxl-split.sh` (guards: both 16 GB
cards idle, ports free; the 32 GB card and the live stack stay untouched).