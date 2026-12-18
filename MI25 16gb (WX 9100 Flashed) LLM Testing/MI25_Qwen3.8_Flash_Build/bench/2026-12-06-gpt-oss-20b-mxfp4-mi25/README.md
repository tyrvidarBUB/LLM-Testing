# gpt-oss-20b MXFP4 on one MI25

Three rounds, local evening of 2026-12-05 (UTC 2026-12-06). This is a llama.cpp speed card. It uses the same prompt texts and the same 512-token cap as the performance stage of `strata-qwen38-thinking-v1-draft.1`. It does not send that protocol's thinking flags, and it does not score the sanity cases. The raw rows are [results.jsonl](results.jsonl).

## Hardware and software

This is the 2026-12-05 machine. The CPU is a Xeon E5-2697 v4 (Broadwell-EP, 18 cores / 36 threads, 2.30 GHz base, 3.6 GHz max, AVX2, no AVX-512). It replaces the Xeon E5-2690 v3 (Haswell-EP, 12 cores / 24 threads, 2.60 GHz base, 3.5 GHz max) used for the older IQ3_S reports. An Instinct MI50 32 GB (gfx906) is installed beside the two MI25s. RAM is 8×16 GB ECC DDR4, 125.7 GiB. The older reports' PCI addresses are from the previous slot map.

- Inference GPU: one flashed Instinct MI25 / Radeon Pro WX 9100, gfx900, 16368 MiB, PCI 0000:08:00.0, Vulkan1, HIP 2. Power cap 170 W. No layer split. The 256 MB BAR is what llama.cpp uses.
- This card shares its PLX PEX 8747 Gen3 x16 uplink with the Quadro P2000 display card (PCI 0000:05:00.0, Vulkan0). The Quadro did not hold a model.
- The other MI25 (PCI 0000:0d:00.0, Vulkan2) and the Instinct MI50 (PCI 0000:10:00.0, Vulkan3, HIP 0) were idle. Gemma was stopped. The MI50 server was stopped.
- After the 16k rounds the card held about 14279 MiB of 16368 MiB. During the run it peaked at 66°C edge, 76°C junction, and 80°C HBM. One power sample read 184 W. The cap stayed 170 W.
- CPU threads for llama.cpp: 8. The extra cores of the E5-2697 v4 do not raise this GPU-resident decode.
- llama.cpp 0.7.0-dev, build 11946, commit `8ca4060b7`, official Ubuntu x64 Vulkan build. RADV, Mesa 26.3.1 kisak. Kernel 7.0.0-44-generic. Linux Mint 22.3.
- The bench client used `http://127.0.0.1:<port>`. The everyday launcher listens on all interfaces. That does not change the GPU rate.

## Model and configuration

- Weights: `gpt-oss-20b-MXFP4.gguf`, 12109566624 bytes. Alias `gpt-oss-20b`.
- One MI25, `-dev Vulkan1 -sm none -ngl 999 --fit off`. Context 131072, the trained maximum. f16 KV. Batch 512. Flash attention on. Parallel 1.
- Server reasoning effort: low. The request did not raise it. Temperature 0, fixture seed, `cache_prompt` false, `max_tokens` 512.
- Sampling in the everyday launcher is the server default apart from `--reasoning-effort low`. This card forced temperature 0 so the three rounds measure the same path.

## Method

One warm-up, excluded from the table, then three rounds of the short, 4k, and 16k prompt texts from `bench/prompts/standard-v1`. The client sent one request at a time. Prompt and decode tok/s are llama.cpp's own `timings`. Time to first token is `prompt_ms`, the prefill, because the prompt cache was off. Early end-of-sequence is kept. A row that hits 512 tokens is capped (`finish_reason` length). No request was retried.

The prompt files are named for the Qwen tokenizer. This model's tokenizer counted 95, 3057, and 12115 prompt tokens.

## Results

| Case | Prompt tokens | Prompt tok/s | Decode tok/s | TTFT s | Output tokens | Capped |
| --- | ---: | --- | --- | --- | --- | ---: |
| short | 95 | 186.0 (185.3-186.4) n=3 | 72.9 (72.6-73.6) n=3 | 0.51 | 512, 512, 512 | 3/3 |
| prompt-4k | 3057 | 692.9 (691.0-701.8) n=3 | 71.6 (71.2-74.2) n=3 | 4.40 | 512, 436, 512 | 2/3 |
| prompt-16k | 12115 | 509.5 (507.8-512.7) n=3 | 66.4 (65.8-67.5) n=3 | 23.75 | 342, 482, 502 | 0/3 |

Cells are median (min-max). Short prompts are about 95 tokens, so their prompt rate includes a fixed per-request cost. Read prompt speed from the 4k and 16k rows. The 16k prefill is slower than the 4k prefill on this card. Decode stays in the mid-60s to low-70s.

The warm-up, excluded above, generated 128 tokens at 75.1 tok/s.

## Limitations

- No request failed.
- This is not protocol `strata-qwen38-thinking-v1-draft.1`. Sanity checks were not run. Thinking was the server's low effort, and temperature was 0.
- The 512-token cap counts reasoning and the answer together. Two of the three 4k rounds hit that cap.
- The other two compute GPUs were idle. The Quadro was driving the desktop.
- The server was stopped after this measurement.
