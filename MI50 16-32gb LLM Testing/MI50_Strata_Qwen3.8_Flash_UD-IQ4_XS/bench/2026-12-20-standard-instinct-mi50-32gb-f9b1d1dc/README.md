# Strata standard benchmark: Radeon Instinct MI50 32GB

Protocol `strata-qwen38-thinking-v1-draft.1` (draft), run `20261220T234537Z-f9b1d1dc`, started 2026-12-20T23:45:37Z. **Status: complete.**

Written by `strata bench run`. The machine-readable result is [results.json](results.json); every request, its raw usage and timings and the client event offsets are in [outputs.jsonl](outputs.jsonl).

## Hardware and software

- GPU: Radeon Instinct MI50 32GB
- CPU: Intel(R) Xeon(R) CPU E5-2697 v4 @ 2.30GHz; RAM: 125.7 GiB
- Storage of the model files: nvme PCIe SSD (nvme)
- OS: Linux Mint 22.3 7.0.0-44-generic; drivers: not measured; runtime: not measured
- Strata commit: `d9b4e0486b97a1bd56902c339c18f33eca70fcef`; engine 0.1.72; release build
- Background work: One OpenCode agent session sharing this same single-slot engine, including the benchmark client itself. Cinnamon on X11 composited on the Quadro P2000. Two MI25s idle and hold no model.

## Model and configuration

- Model: qwen3.8-flash-next-unsloth-ud-iq4_xs; quantization UD-IQ4_XS; revision not measured; source revision not measured
- Files: `Qwen3.8-Flash-Next-UD-IQ4_XS-00001-of-00003.gguf` `5ce89370720f8bf9...`; `Qwen3.8-Flash-Next-UD-IQ4_XS-00002-of-00003.gguf` `577a38a2392b40ca...`; `Qwen3.8-Flash-Next-UD-IQ4_XS-00003-of-00003.gguf` `d4634e6d84f0ebb0...`
- Track: **custom** (VlDubr strata-mi50 branch mi50 d9b4e048, engine 0.1.72, gfx906 source build. One Instinct MI50 32GB, HIP 0, PCI 0000:10:00.0, 225 W cap, no layer split. Unsloth UD-IQ4_XS, MTP spec 4 (spec-min-p 0.5), int8 KV, kv-resident 32768, ple-io ram (table not memlocked), expert-cache auto, prefill auto, conversation cache 0, pool-workers 17. CPU vision reader is loaded; this suite is text. STRATA_HIP_PROMPT_F16=1, STRATA_ARENA_MMAP=0, STRATA_ROUTE_TAIL_SKIP=0. The engine was already up and serving an OpenCode agent (the person running this benchmark); the runner did not start it and the model was not reloaded.)
- Context 262144 tokens; server capacity 1 slot(s)
- Sampling: temperature 1.0, top_p 0.95, top_k 20, min_p 0.0, presence_penalty 0.0, repetition_penalty 1.0, reasoning_effort xhigh; thinking on, preserved
- Engine options: `config.json`; chat template: `provenance/chat_template.jinja`

## Method

The frozen requests of `bench/prompts/standard-v1` (corpus `e75eff8b9feea04f...`) were sent over loopback HTTP, streaming, one at a time, in this order: 1 warm-up (excluded), 3 repetitions of the short, 4K and 16K prompts, and the twelve sanity checks. Prompt and decode speed are the engine's own `timings`; time to first token is the client's monotonic clock from dispatch to the first nonempty reasoning, answer or tool-call delta. No request was retried. Time after the model loaded: 4 min 5 s.

## Results

| Case | Prompt tok/s | Decode tok/s | TTFT s | First answer s | Total s | Capped |
| --- | --- | --- | --- | --- | --- | --- |
| short | n/a | 53.8 (51.6-55.5) n=3 | 1.18 (1.09-1.20) n=3 | 2.93 (2.39-3.47) n=3 | 6.1 (5.8-6.5) n=3 | 0/3 |
| prompt-4k | 635.4 (632.8-637.2) n=3 | 55.3 (54.8-56.8) n=3 | 6.48 (6.46-6.50) n=3 | 11.03 (9.67-11.27) n=3 | 15.7 (15.4-15.8) n=3 | 2/3 |
| prompt-16k | 783.9 (783.8-786.5) n=3 | 55.5 (52.8-55.7) n=3 | 20.95 (20.88-20.96) n=3 | 26.03 (25.56-26.50) n=2 | 30.1 (30.1-30.6) n=3 | 3/3 |

Cells are median (min-max) n=samples. Short is a prompt of about 80 tokens: its prompt rate is dominated by the fixed cost of a request, so it is not shown; read prompt speed from prompt-4k and prompt-16k. Capped = requests that reached the 512-token cap, reasoning and answer together. A capped request's total time is the time to the cap, not to an answer, and it has no first-answer time when it was still reasoning.

| Phase | Planned | Completed | Truncated | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: | ---: |
| warmup | 1 | 0 | 1 | 0 | 0 |
| performance | 9 | 4 | 5 | 0 | 0 |
| sanity | 12 | 12 | 0 | 0 | 0 |
| concurrency | 12 | 5 | 7 | 0 | 0 |

Sanity checks: **12 of 12**.

| Case | Result | Reason |
| --- | --- | --- |
| I1 | pass | the expected JSON value |
| I2 | pass | the expected JSON value |
| I3 | pass | the expected JSON value |
| I4 | pass | the exact expected text |
| R1 | pass | the exact expected text |
| R2 | pass | the exact expected text |
| R3 | pass | the exact expected text |
| R4 | pass | the expected JSON value |
| T1 | pass | the expected tool call |
| T2 | pass | the expected tool call |
| T3 | pass | the expected tool call |
| T4 | pass | the expected tool call |

Concurrency rounds (four requests released together):

| Round | Wall s | Output tokens | Aggregate tok/s | Failed |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 39.899005 | 1947 | 48.798209 | 0 |
| 2 | 39.949702 | 1945 | 48.68622 | 0 |
| 3 | 40.742319 | 1928 | 47.321803 | 0 |

## Failures, exclusions and limitations

- No request failed.
- Excluded from speed summaries: concurrency-r3-c4: first_answer_s is not available for this request
- Excluded from speed summaries: performance-prompt-16k-r2: first_answer_s is not available for this request
- Prompt-prefix reuse is the shared template prefix only; the cache was not emptied between requests, and the expert cache stays warm and evolves. These are not cold-model measurements.
- Output caps include reasoning; a request that reaches its cap is `truncated` and fails its sanity check.
- The runner cannot see other programs on the machine, the repeat-stop and loop-recovery switches of the server, or the quantization repository's revision; see `missing` in results.json for every value it could not read.
- The server had answered 25 request(s) before this run.
