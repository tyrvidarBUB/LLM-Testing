# Qwen3.8-Flash-Next UD-IQ4_XS on one Instinct MI50 32 GB — Strata deep benchmark

The model that writes these lines, measured by the machine it is serving on. `strata bench run` on the
Strata standard protocol `strata-qwen38-thinking-v1-draft.1`, the required suite (warm-up, three
repetitions of short / 4K / 16K prompts, twelve sanity checks) **plus the optional concurrency stage** —
the deepest run the protocol defines — against the running server, followed by thermals, engine counters
and a two-week reproducibility check.

| | |
|---|---|
| Card | AMD Instinct MI50 32 GB, gfx906, PCI `0000:10:00.0`, HIP 0, 34342961152 B VRAM, 4096-bit HBM |
| Power cap | 225 W, read back as 225.0 W, never changed. Required suite: 166 W avg, 282 W peak 2 s sample |
| Thermals | Junction max **95 °C** (critical 100 °C), HBM max 67 °C (critical 94 °C), started warm at 66 °C |
| CPU / RAM | Xeon E5-2697 v4 (18 cores / 36 threads, AVX2), 125.7 GiB. 17 CPU expert pool workers |
| Other GPUs | Two flashed MI25s (HIP 1, HIP 2) idle and holding no model; a Quadro P2000 drives the display |
| Engine | Strata **0.1.72**, gfx906 source build, `d9b4e0486b97a1bd56902c339c18f33eca70fcef` (`VlDubr/strata-mi50`, branch `mi50`), ROCm 10.0.0 HIP runtime |
| Model | Qwen3.8-Flash-Next Unsloth **UD-IQ4_XS**, 3-shard GGUF, SHA-256 `5ce89370720f8bf9…`, `577a38a2392b40ca…`, `d4634e6d84f0ebb0…`; expert profile `8f59b4aa8873209d…` |
| Server | `strata --serve`, one slot, ctx **262,144**, int8 KV with `--kv-resident 32768`, `--ple-io ram`, MTP draft `--spec 4 --spec-min-p 0.5`, `--conversation-cache-mib 0`, `--prefill auto`, `--expert-cache auto` (10,638 of 24,576 slots, 43.3 % coverage, 23.99 GiB) |
| Env | `STRATA_HIP_PROMPT_F16=1`, `STRATA_ARENA_MMAP=0`, `STRATA_ROUTE_TAIL_SKIP=0`, gfx906 default speed switches on |
| Sampling | temperature 1.0, top_p 0.95, top_k 20, min_p 0.0, presence 0.0, repetition 1.0, `reasoning_effort` xhigh, thinking on and preserved |
| Served on | `http://127.0.0.1:<port>` (API key required), launched by `~/ai/run-strata-mi50-ud-iq4_xs.sh` |
| Date | 2026-12-20, run `20261220T234537Z-f9b1d1dc` |

The 32 GB card does not hold the model. The 55.4 GiB expert arena and the 26.8 GiB n-gram table live in
system RAM, 31.47 GiB of VRAM is filled with the projections, the int8 KV resident set, the MTP draft head
and 10,638 expert cache slots, and the engine streams to it over a Gen3 x16 link it measured at 13.2 GB/s.
During the run a **median 99.5 % of KV block reads** (worst block 96.4 %) **and a median 92.9 % of expert
lookups still hit VRAM**.

## Results

Protocol run `20261220T234537Z-f9b1d1dc`: **21 of 21 required requests, 0 failed, 0 skipped, sanity 12 of 12**
(instruction 4/4, retrieval 4/4, tool calls 4/4), plus three concurrency rounds with 0 failures.

| Case | Prompt tok/s | Decode tok/s | TTFT s | First answer s | Capped at 512 |
| --- | --- | --- | --- | --- | --- |
| short (~80 tok) | n/a, fixed cost | 53.8 (51.6-55.5) | 1.18 (1.09-1.20) | 2.93 (2.39-3.47) | 0/3 |
| prompt-4k | 635.4 (632.8-637.2) | 55.3 (54.8-56.8) | 6.48 (6.46-6.50) | 11.03 (9.67-11.27) | 2/3 |
| prompt-16k | 783.9 (783.8-786.5) | 55.5 (52.8-55.7) | 20.95 (20.88-20.96) | 26.03 (25.56-26.50) | 3/3 |

* Required suite 245.9 s, optional stage 120.7 s.
* **Prefix reuse never fired**: `cached_tokens` 0 on all 34 requests, so these are cold-prefill rates.
* 16k prompts prefill **23 % faster per token** than 4k (full 32k-capable chunks against a partial last one),
  and the three 16k prefills varied by 71 ms out of 20.9 s.
* Decode is set by output length, not context: 50.2-58.5 tok/s on requests that ran to the 512-token cap,
  48.6-70.0 tok/s on the short sanity answers, with **5,998 of 9,089 MTP drafts accepted (66.0 %)**.
* **Four clients on one slot**: 48.8 / 48.7 / 47.3 tok/s aggregate per round, which is 88-90 % of one stream —
  throughput stays flat and the queue absorbs everything. First token across the 12 clients: **1.25 s to
  32.08 s**, strict first-come, bounded at about 30 s by the output cap.
* Two weeks after the first MI50 run of this protocol on this machine, every rate reproduced within a few
  percent (prefill within 0.6 %) — from a warm, already-serving engine rather than a cold load.

Full read, caveats and the things this run deliberately does not settle:
[bench/2026-12-20-standard-instinct-mi50-32gb-f9b1d1dc/operator/ANALYSIS.md](bench/2026-12-20-standard-instinct-mi50-32gb-f9b1d1dc/operator/ANALYSIS.md).

## What is here

```
bench/
  README.md                                            which runs belong in the same table
  2026-12-20-standard-instinct-mi50-32gb-f9b1d1dc/
    README.md results.json outputs.jsonl config.json    runner output, untouched
    provenance/                                        chat template, corpus manifest and build
    operator/ANALYSIS.md                               the write-up
    operator/                                          sysfs thermals, engine request and load logs, the two scripts
```

`results.json` is the machine-readable result (`strata-standard-benchmark` schema 1) and `outputs.jsonl`
carries every request with its raw usage, engine timings and client event offsets. `strata bench report
<folder>` re-validates them; the operator files are separate so the runner's own hashes stay intact.

## Reproduce

```sh
cd ~/ai/strata-mi50/terminal
STRATA_API_KEY="$(cat ~/ai/strata-api-key)" \
  .venv/bin/python strata.py bench run \
    --url http://127.0.0.1:<port> --suite standard-v1 --optional-concurrency \
    --track custom --quantization UD-IQ4_XS --track-notes '…' --output human
```

`bench/…/operator/run-bench.sh` is the full command with all the metadata flags, and `operator/monitor.sh`
is the 2 s sysfs sampler that produced `gpu-samples.tsv`. Both take about 11 minutes: 4 to 5 minutes of
model-file hashing, then 6 minutes of measurement. To get a `started_engine: true` run that satisfies the
protocol's fresh-load condition, stop the serving engine first and use
`--profile` instead of `--url` — but the engine that serves this session is the one you would be shutting down.

See also: the [MI25 Qwen3.8 Flash-Next IQ3_S build](../../MI25%2016gb%20(WX%209100%20Flashed)%20LLM%20Testing/MI25_Qwen3.8_Flash_Build/)
for the gfx900 setup document, and [STRATA-MI25-SETUP.md](../../MI25%2016gb%20(WX%209100%20Flashed)%20LLM%20Testing/MI25_Qwen3.8_Flash_Build/STRATA-MI25-SETUP.md)
for building and running Strata on this class of AMD hardware.
