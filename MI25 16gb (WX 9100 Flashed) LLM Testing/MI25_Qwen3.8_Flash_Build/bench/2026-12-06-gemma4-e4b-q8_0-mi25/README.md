# Gemma 4 E4B Q8_0 on one MI25

Three rounds, local evening of 2026-12-05 (UTC 2026-12-06). This is a llama.cpp speed card. It uses the same prompt texts and the same 512-token cap as the performance stage of `strata-qwen38-thinking-v1-draft.1`. It does not send that protocol's thinking flags, and it does not score the sanity cases. The raw rows are [results.jsonl](results.jsonl).

## Hardware and software

This is the 2026-12-05 machine. The CPU is a Xeon E5-2697 v4 (Broadwell-EP, 18 cores / 36 threads, 2.30 GHz base, 3.6 GHz max, AVX2, no AVX-512). It replaces the Xeon E5-2690 v3 (Haswell-EP, 12 cores / 24 threads, 2.60 GHz base, 3.5 GHz max) used for the older IQ3_S reports. An Instinct MI50 32 GB (gfx906) is installed beside the two MI25s. RAM is 8×16 GB ECC DDR4, 125.7 GiB. The older reports' PCI addresses are from the previous slot map.

- Inference GPU: one flashed Instinct MI25 / Radeon Pro WX 9100, gfx900, 16368 MiB, PCI 0000:0d:00.0, Vulkan2, HIP 1. Power cap 170 W. No layer split. The 256 MB BAR is what llama.cpp uses.
- This card shares its PLX PEX 8747 Gen3 x16 uplink with the Instinct MI50 (PCI 0000:10:00.0, Vulkan3, HIP 0). The MI50 was idle, about 20 MiB. The other MI25 (PCI 0000:08:00.0, Vulkan1) was idle after the gpt-oss run. The Quadro P2000 (PCI 0000:05:00.0, Vulkan0) is the display card and did not hold a model.
- After the rounds the card held about 8201 MiB of 16368 MiB, including the F16 vision projector. During the run it peaked at 75°C edge, 87°C junction, and 86°C HBM. One power sample read 178 W. The cap stayed 170 W.
- CPU threads for llama.cpp: 8. The extra cores of the E5-2697 v4 do not raise this GPU-resident decode.
- llama.cpp 0.7.0-dev, build 11946, commit `8ca4060b7`, official Ubuntu x64 Vulkan build. RADV, Mesa 26.3.1 kisak. Kernel 7.0.0-44-generic. Linux Mint 22.3.

## Model and configuration

- Weights: Unsloth `gemma-4-E4B-it-Q8_0.gguf`, 8192953472 bytes. Alias `gemma-4-e4b`. Architecture gemma4, about 7.5B parameters, trained context 131072.
- Vision projector: Unsloth `mmproj-F16.gguf`, 990372672 bytes, loaded on the same MI25. F16, because RADV Vega has no hardware BF16 path. The rounds were text. The projector stayed resident.
- One MI25, `-dev Vulkan2 -sm none -ngl 999 --fit off`. Context 131072, the trained maximum. f16 KV. Batch 512. Flash attention on. Parallel 1. Thinking off. Server sampling temp 1.0, top-k 64, top-p 0.95.
- The measurement overrode temperature to 0 and sent the fixture seed, `cache_prompt` false, and `max_tokens` 512. Thinking stayed off.

## Method

One warm-up, excluded from the table, then three rounds of the short, 4k, and 16k prompt texts from `bench/prompts/standard-v1`. The client sent one request at a time. Prompt and decode tok/s are llama.cpp's own `timings`. Time to first token is `prompt_ms`, the prefill, because the prompt cache was off (`cache_n` was 0 on every row). Early end-of-sequence is kept. A row that hits 512 tokens is capped (`finish_reason` length). No request was retried.

The prompt files are named for the Qwen tokenizer. This model's tokenizer counted 35, 3839, and 15486 prompt tokens.

## Results

| Case | Prompt tokens | Prompt tok/s | Decode tok/s | TTFT s | Output tokens | Capped |
| --- | ---: | --- | --- | --- | --- | ---: |
| short | 35 | 122.0 (117.7-122.1) n=3 | 38.5 (38.1-40.0) n=3 | 0.29 | 512, 512, 512 | 3/3 |
| prompt-4k | 3839 | 299.5 (298.8-299.8) n=3 | 36.9 (35.0-38.3) n=3 | 12.82 | 367, 367, 367 | 0/3 |
| prompt-16k | 15486 | 276.5 (276.0-278.4) n=3 | 33.3 (31.3-33.3) n=3 | 56.0 | 336, 488, 353 | 0/3 |

Cells are median (min-max). The short prompt is 35 tokens, so its prompt rate includes a fixed per-request cost. Read prompt speed from the 4k and 16k rows. Decode stays in the mid-30s. The 16k prefill is a little slower than the 4k prefill.

The warm-up, excluded above, generated 128 tokens at 40.9 tok/s.

## Limitations

- No request failed.
- This is not protocol `strata-qwen38-thinking-v1-draft.1`. Sanity checks were not run. Thinking was off, and temperature was 0.
- The three short rounds hit the 512-token cap, so that decode rate is the time to the cap.
- The other two compute GPUs were idle. The Quadro was driving the desktop.
- The server was left running on port <port> after this measurement, vision projector loaded, context 131072.
