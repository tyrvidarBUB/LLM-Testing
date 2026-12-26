# Qwen4-35B-A3B UD-Q4_K_XL v2.2.0 — server-probe bench round (MI50 32 GB, 2026-12-26)

Fills the gap left by the v2.1.3 evaluation in `REPORT.md`: the first measured round on
**Ruby gfx906 v2.2.0** on the 32 GB MI50, probed against the live server.

| | |
|---|---|
| Card | AMD Instinct MI50 32 GB, PCI `0000:10:00.0`, gfx906 |
| Power cap | 225 W; package-power sensor reports N/A on this card — **not recorded this round** |
| CPU | Xeon E5-2697 v4 |
| Ruby | v2.2.0, commit `9761cca` (`ruby-gfx906-220/build-gfx906/`) — the live server |
| ROCm | TheRock core-10.0 |
| Model | `Qwen4-35B-A3B-UD-Q4_K_XL` 2 shards (24,719,106,144 + 11,520,258,240 B), Unsloth dynamic |
| MTP draft | `mtp-Qwen4-35B-A3B-1207-Q8_0.gguf` (915,170,816 B), depth 4 (`--mtp auto`) |
| Server | `g9-server --ctx 452608 --kv q8_0 --mtp auto`, one slot, no API key, loopback; thinking on at template default; temperature 0 |
| VRAM at idle | ~31.4 GiB used (2026-12-26 probe) |
| Date | 2026-12-26 |

## Method

- **Cool-down gate:** GPU junction ≤ 40 °C before timed runs (observed 67 → 31 °C at start,
  36 °C at end; watchdog 85 °C — no throttle).
- **Idle verification:** `/metrics` counters static over 5 s before each probe.
- **Prompts:** random sentinel text (random hex words), per-probe seed to defeat the prefix
  cache; sized via `/tokenize`; the engine's own `prompt_tokens` is reported per probe
  (chat-template overhead included).
- **Rates:** engine-side from `/metrics` deltas (`prompt_seconds_total`,
  `tokens_predicted_seconds_total`); client-side TTFT from streaming. Two runs per probe,
  alternating order.
- **Not measurable this round:** MTP draft acceptance (no counter exposed) and package power
  (sensor N/A). Stated rather than omitted.
- **Round A caveat:** the first attempt had a prompt-sizing bug — its "pp4096"/"pp16384"
  probes actually prefilled 63,594 / 255,206 tokens. Those two are kept, relabeled, as
  deep-context prefill points; the standard suite was re-run clean (round B). Raw logs for
  both rounds: `run-2026-12-26-v220/run.jsonl`.

## Results

### Prefill (max_tokens = 1; rate = engine prompt_tokens / prompt_seconds)

| prompt tokens (engine) | run 1 | run 2 | mean |
|---|---|---|---|
| 4,208 / 4,116 | 1325.8 | 1343.2 | **1334.5** |
| 17,116 / 16,402 | 1368.3 | 1363.0 | **1365.7** |
| 63,594 (round A) | 1351.8 | 1357.2 | **1354.5** |
| 255,206 (round A) | 1235.5 | 1234.9 | **1235.2** |

Prefill is flat ~1330–1370 tok/s from 4k to 64k, then −9 % at 255k. Consistent with the
v2.1.3 ladder (flat 1297–1374 from 2.5k to 49.6k, `REPORT.md`).

### Decode (engine `tokens_predicted` deltas; MTP depth 4 active in all rows)

| probe | context (engine prompt tokens) | run 1 | run 2 | mean | TTFT |
|---|---|---|---|---|---|
| tg128 | 84 | 220.8 | 236.5 | **228.6** | 0.13 s |
| tg512 | 82 | 193.8 | 201.7 | **197.8** | 0.12 s |
| tg512 | 16,735 / 16,485 | 160.4 | 160.6 | **160.5** | 12.28 / 12.13 s |

### Reading

- **Decode is context-dependent:** ~198–229 tok/s at ~80-token context vs **160.5 at 16k
  context**. The v2.1.3 records (157.6–175.4, sustain ≈167) were on multi-hundred-token
  prompts — the same band. Do not compare the ~200+ figures against those without noting
  context.
- **vs v2.1.3 on the same card:** prefill 1334.5 @4k vs 1310.5–1327.7 (+0.5…+1.9 %); the
  decode figures are not like-for-like swaps (context differs), see above.
- TTFT at 16k (12.1–12.3 s) matches the 16k prefill rate (16,402–17,116 tokens at
  ~1365 tok/s) — internally consistent.

## Limitations

Single slot; live server shared with interactive use during authoring (idle-verified per
probe). Thinking on at template default — reasoning tokens count toward generation. MTP
acceptance and package power not exposed (see Method). Two runs per probe; within-round
spread ≤ 7 % on decode, ≤ 1.4 % on prefill.

## Reproduce

`run-2026-12-26-v220/bench-qwen4-mi50-32gb.py` — stdlib-only Python; points at the loopback
server (`BASE` constant); adjust host/port and model id for your deployment. Raw logs:
`run-2026-12-26-v220/run.jsonl`.