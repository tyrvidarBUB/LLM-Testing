# Benchmarks — Qwen3.8-Flash-Next UD-IQ4_XS, Strata, one MI50 32 GB

## 2026-12-20 — standard suite plus the optional concurrency stage

[2026-12-20-standard-instinct-mi50-32gb-f9b1d1dc](2026-12-20-standard-instinct-mi50-32gb-f9b1d1dc/) —
protocol `strata-qwen38-thinking-v1-draft.1`, run `20261220T234537Z-f9b1d1dc`, **complete**: 21 of 21
required requests, 0 failed, 0 skipped, sanity **12 of 12**, then the optional stage, 3 rounds of four
requests released together, 0 failed. Decode 53.8 / 55.3 / 55.5 tok/s on short / 4k / 16k, prefill
635.4 tok/s at 4k and 783.9 tok/s at 16k, TTFT 1.18 / 6.48 / 20.95 s. Four clients on the one slot:
48.8, 48.7 and 47.3 tok/s in total per round, first token between 1.25 s and 32.08 s. Junction peaked at
95 °C, 5 °C below critical. [operator/ANALYSIS.md](2026-12-20-standard-instinct-mi50-32gb-f9b1d1dc/operator/ANALYSIS.md)
is the write-up; the folder above the `operator/` subfolder is untouched runner output.

## 2026-12-06 — the same suite, same card, first time

`../../../MI25 16gb (WX 9100 Flashed) LLM Testing/MI25_Qwen3.8_Flash_Build/bench/2026-12-06-standard-1x-mi50-ud-iq4_xs-752bfc43/`
is the earlier MI50 UD-IQ4_XS report. It is filed under the MI25 family folder from before this repo was
consolidated by card family; it is the same card, quant, engine build and protocol, from a freshly loaded
engine, and it did not include the concurrency stage. It is the baseline this run is compared against —
every rate lands within a few percent (see the comparison table in `operator/ANALYSIS.md`). It has been
left where it is rather than moved, so the older reports keep pointing at it.

## Which numbers are comparable

Only runs of protocol `strata-qwen38-thinking-v1-draft.1` on this model belong in this table:

| Report | Track | Engine | Cards | Fresh load | Concurrency stage |
| --- | --- | --- | --- | --- | --- |
| 2026-12-20 `f9b1d1dc` (here) | custom | 0.1.72 `d9b4e048` | 1x MI50 32 GB | no, 25 requests already served | yes, 3 rounds |
| 2026-12-06 `752bfc43` (MI25 folder) | custom | 0.1.72 `d9b4e048` | 1x MI50 32 GB | yes | no |
| 2026-12-02 `020c1d59` (MI25 folder) | custom | 0.1.59.1 `94517b9` | 1x MI25, IQ3_S | yes | no |
| 2026-11-25 `84454468` (MI25 folder) | custom | 0.1.59.1 `94517b9` | 2x MI25, IQ3_S | yes | no |

Qwen3.8-Flash-Next IQ3_S on the MI25s is a different quantization, engine build and card family; those
rows are here to say the four runs are distinguishable, not to line them up in one headline number.
