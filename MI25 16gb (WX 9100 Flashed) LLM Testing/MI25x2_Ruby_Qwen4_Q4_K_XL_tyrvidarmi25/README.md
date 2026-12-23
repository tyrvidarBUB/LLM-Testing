# MI25×2 row split — Ruby Qwen4-35B-A3B UD-Q4_K_XL on tyrvidarmi25

Qwen4-35B-A3B UD-Q4_K_XL on two 16 GB Instinct MI25s (WX9100 VBIOS flashed,
gfx900) in a **second machine** (`tyrvidarmi25`, <redacted-ip> — the box the
two MI25s moved to from `tyrvidarai` on 2026-12-21), as a Ruby **row split**
(`G9_RSPLIT=0,1`) serving stack: chat page + OpenAI API on the house LAN,
host KV, ctx 65536, MTP depth 6 auto.

- Engine: Ruby gfx900, Dec-17 build (`g9-server`, v2.1.1 + 9f68dec era per
  the run-script header), ctx 65536/slot, 1 slot, `G9_KV_HOST=1`, MTP auto →
  **depth 6** (raised from the head file's 3), gap 4, draft vocab 65536.
  mmproj BF16 on the CPU. Custom ROCm SDK copied from `tyrvidarai`.
- Headline: prefill **1287.5 tok/s @4k** (1277.6 @16k — flat), decode
  **160.6 tok/s** with MTP depth 6, **109.4 without** (**+47 %** from MTP).
- Fits with the engine reporting **250880** as the most ctx that fits with
  the head loaded (17.0 of 17.1 GB free at 65536; VRAM 14.9 of 17.2 GB in
  use; host KV 0.9 GB a slot).
- vs the Dec-14 speed run on the same two cards: decode **+11 %** (MTP off),
  MTP decode **+28 %** (d6 vs d1). vs the Dec-21 MI50 16 + Radeon VII layer
  split: prefill 63–66 %, decode 94–96 %.
- **Latest-engine A/B (same day):** `c013e63` built in the ROCm 6.3.4
  container — no win on this machine: RSPLIT decode ties but 16k prefill
  −25 %; layer split (K=23 auto) gives the box's best 16k prefill (1429.7,
  +12 %) but decode collapses −37 % on the 256 MB CPU window. Production
  stays on the Dec-17 native row-split build; the latest engine runs on
  demand via `~/run-ruby-qwen4-mi25-docker.sh` (it cannot run natively —
  ROCm 6.3.4 sonames vs the 6.4-generation Strata SDK).
- Smoke `17*23=391` PASS; LAN serving (`/v1/models`, `/health`, streaming
  chat) verified end-to-end from another machine.

## Contents

- `bench/REPORT-2026-12-23-mi25x2-rowsplit.md` — full report: machine, model,
  protocol, results, comparisons, the latest-engine A/B, serving notes,
  caveats.
- `bench/run-2026-12-23/` — raw harness logs (3 rounds + 16k + parallel +
  MTP-off; plus the `c013e63` A/B: `*v221*` RSPLIT and `*v221-split*` layer
  split), server fit/health logs for both MTP states.

Run script: `~/run-ruby-qwen4-mi25.sh` on the box (guards: model files,
gfx900 tensile kernels, `/dev/kfd`, free ports; `CTX=` env raises context).