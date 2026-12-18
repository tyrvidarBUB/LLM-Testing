# Strata standard benchmark: Radeon Instinct MI50 32GB

Protocol `strata-qwen38-thinking-v1-draft.1` (draft), run `20261206T012855Z-752bfc43`, started 2026-12-06T01:28:55Z. **Status: complete.**

Written by `strata bench run`. The machine-readable result is [results.json](results.json); every request, its raw usage and timings and the client event offsets are in [outputs.jsonl](outputs.jsonl).

## Hardware and software

This run is the 2026-12-05 machine. The CPU is a Xeon E5-2697 v4 (Broadwell-EP, 18 cores / 36 threads, 2.30 GHz base, 3.6 GHz max, AVX2, no AVX-512). It replaces the Xeon E5-2690 v3 (Haswell-EP, 12 cores / 24 threads, 2.60 GHz base, 3.5 GHz max) used for the IQ3_S reports already in this repository. An Instinct MI50 32 GB (gfx906) was added beside the two flashed MI25s. RAM is the same 8×16 GB ECC DDR4, 125.7 GiB. PCI addresses in the older IQ3_S folders are from the previous slot map.

- Inference GPU: one AMD Instinct MI50 32 GB, gfx906, product Radeon Instinct MI50 32GB, 32752 MiB, PCI 0000:10:00.0, HIP device 0, Vulkan3. The 32 GB BAR is fully CPU-visible. HBM is 4096-bit. Power cap is 225 W and was left there. No layer split. There is no XGMI link.
- The MI50 shares a PLX PEX 8747 Gen3 x16 uplink with one MI25 at PCI 0000:0d:00.0 (Vulkan2, HIP 1). The engine measured 13.2 GB/s host-to-device on that link. The other MI25, PCI 0000:08:00.0 (Vulkan1, HIP 2), shares the second Gen3 x16 uplink with the Quadro P2000 display card at PCI 0000:05:00.0. Both MI25s stayed idle. The Quadro did not hold a model.
- During the timed requests the MI50 peaked at 71°C edge, 99°C junction, and 72°C HBM. Junction critical is 100°C and HBM critical is 94°C. One sysfs power sample read 276 W. The cap stayed 225 W.
- Expert cache: 10638 slots, 23.99 GiB, about 43% of the ranked profile. KV resident is 32768 of 262144 cells, int8, with about 3.09 GiB of K/V pinned in RAM. The 16k prompts read on the order of 145–150 MiB from RAM. Decode expert-cache hit on the performance requests was about 91–94%.
- CPU: Intel Xeon E5-2697 v4. The server used 17 pool workers plus the host thread. RAM: 125.7 GiB.
- Storage of the model files: NVMe PCIe SSD.
- OS: Linux Mint 22.3, kernel 7.0.0-44-generic. HIP runtime: ROCm 10.0.0. Strata commit `d9b4e0486b97a1bd56902c339c18f33eca70fcef`, engine 0.1.72. `results.json` labels `build_kind` as release because the runner looks for a `.git` directory beside its terminal folder. The binary is the gfx906 source build from that commit.
- Background work: Cinnamon on X11, composited on the Quadro. Gemma and gpt-oss-20b were stopped. No other model was loaded.

## Model and configuration

- Model: qwen3.8-flash-next-unsloth-ud-iq4_xs; quantization UD-IQ4_XS; revision not measured; source revision not measured
- Files: `Qwen3.8-Flash-Next-UD-IQ4_XS-00001-of-00003.gguf` `5ce89370720f8bf9...`; `Qwen3.8-Flash-Next-UD-IQ4_XS-00002-of-00003.gguf` `577a38a2392b40ca...`; `Qwen3.8-Flash-Next-UD-IQ4_XS-00003-of-00003.gguf` `d4634e6d84f0ebb0...`; `expert-profile.bin` `8f59b4aa8873209d...`
- Track: **custom** (VlDubr mi50 branch d9b4e048, engine 0.1.72, gfx906 source build. One Instinct MI50 32GB, HIP 0, PCI 0000:10:00.0. Unsloth UD-IQ4_XS, MTP spec 4, int8 KV, kv-resident 32768, ple-io ram, conversation cache 0, pool-workers 17. CPU vision reader is loaded; this suite is text. STRATA_HIP_PROMPT_F16=1, STRATA_ARENA_MMAP=0, STRATA_ROUTE_TAIL_SKIP=0. The gfx900 experimental switches are unset. The benchmark starts the engine.)
- Context 262144 tokens; server capacity 1 slot(s)
- Sampling: temperature 1.0, top_p 0.95, top_k 20, min_p 0.0, presence_penalty 0.0, repetition_penalty 1.0, reasoning_effort xhigh; thinking on, preserved
- Engine options: `config.json`; chat template: `provenance/chat_template.jinja`

## Method

The frozen requests of `bench/prompts/standard-v1` (corpus `e75eff8b9feea04f...`) were sent over loopback HTTP, streaming, one at a time, in this order: 1 warm-up (excluded), 3 repetitions of the short, 4K and 16K prompts, and the twelve sanity checks. Prompt and decode speed are the engine's own `timings`; time to first token is the client's monotonic clock from dispatch to the first nonempty reasoning, answer or tool-call delta. No request was retried. Time after the model loaded: 4 min 8 s.

## Results

| Case | Prompt tok/s | Decode tok/s | TTFT s | First answer s | Total s | Capped |
| --- | --- | --- | --- | --- | --- | --- |
| short | n/a | 56.4 (55.6-59.3) n=3 | 1.16 (1.07-1.19) n=3 | 2.80 (1.83-3.98) n=3 | 6.8 (4.8-7.5) n=3 | 0/3 |
| prompt-4k | 631.7 (627.9-633.6) n=3 | 54.5 (51.9-57.6) n=3 | 6.53 (6.51-6.55) n=3 | 13.73 (12.13-15.56) n=3 | 15.9 (15.4-16.4) n=3 | 3/3 |
| prompt-16k | 782.2 (781.0-786.8) n=3 | 52.5 (50.2-52.9) n=3 | 21.01 (20.88-21.03) n=3 | 28.68 (28.68-28.68) n=1 | 30.8 (30.5-31.2) n=3 | 3/3 |

Cells are median (min-max) n=samples. Short is a prompt of about 80 tokens: its prompt rate is dominated by the fixed cost of a request, so it is not shown; read prompt speed from prompt-4k and prompt-16k. Capped = requests that reached the 512-token cap, reasoning and answer together. A capped request's total time is the time to the cap, not to an answer, and it has no first-answer time when it was still reasoning.

| Phase | Planned | Completed | Truncated | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: | ---: |
| warmup | 1 | 0 | 1 | 0 | 0 |
| performance | 9 | 3 | 6 | 0 | 0 |
| sanity | 12 | 12 | 0 | 0 | 0 |
| concurrency | 0 | 0 | 0 | 0 | 0 |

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

## Failures, exclusions and limitations

- No request failed.
- Excluded from speed summaries: performance-prompt-16k-r2: first_answer_s is not available for this request
- Excluded from speed summaries: performance-prompt-16k-r3: first_answer_s is not available for this request
- Prompt-prefix reuse is the shared template prefix only; the cache was not emptied between requests, and the expert cache stays warm and evolves. These are not cold-model measurements.
- Output caps include reasoning; a request that reaches its cap is `truncated` and fails its sanity check.
- The runner cannot see other programs on the machine, the repeat-stop and loop-recovery switches of the server, or the quantization repository's revision; see `missing` in results.json for every value it could not read.
- The server had answered no request before this run (a freshly loaded engine).

## Compared with the IQ3_S reports

The folders `2026-12-02-standard-1x-mi25-020c1d59` and `2026-11-25-standard-2x-mi25-84454468` used Qwen3.8-Flash-Next IQ3_S on the MI25s, on the E5-2690 v3, before this MI50 was installed. Same protocol, thinking on, reasoning effort xhigh. One MI25 decoded at about 25–28 tok/s and prefilled at about 242 tok/s (4k) and 300 tok/s (16k). Two MI25s decoded at about 28–32 tok/s. This MI50 UD-IQ4_XS run decoded at about 52–56 tok/s and prefilled at about 632 tok/s (4k) and 782 tok/s (16k). Sanity was 12 of 12 on this run and on both of those.

An earlier pass the same evening, taken while Gemma 4 E4B sat idle on the shared switch, landed in the same band: short decode 56.6, 4k 635.3 / 53.6, 16k 782.3 / 52.8, sanity 12 of 12. The runner marked that pass nonconforming because the commit file was not in place yet. This folder is the run to cite.
