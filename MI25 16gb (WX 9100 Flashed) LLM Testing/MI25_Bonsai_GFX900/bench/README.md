# Benchmarks

One MI25, 2026-12-07. Ternary Bonsai 2.5 27B, file `Ternary-Bonsai-2.5-27B-Q2_0.gguf` (7673194848 bytes, 7.14 GiB, 26.90 B parameters, architecture qwen35).

## Machine

Same box as [MI25_Qwen3.8_Flash_Build](https://github.com/tyrvidarBUB/MI25_Qwen3.8_Flash_Build/blob/main/bench/README.md). Xeon E5-2697 v4, 18 cores / 36 threads, AVX2, no AVX-512. About 125 GB of RAM. Two flashed Instinct MI25s (gfx900, 16 GB, 170 W cap, 256 MB BAR) and one Instinct MI50 (gfx906, 32 GB). The Quadro P2000 only drives the display. No XGMI. One MI25 shares a PLX uplink with the MI50. The other shares the second uplink with the Quadro.

The HIP run used the MI25 at PCI `0000:0d:00.0` (the one next to the MI50). `HIP_VISIBLE_DEVICES` hid the MI50 and the other MI25. The process saw one device: `ROCm0`, AMD Radeon Pro WX 9100, `gfx900:xnack-`, wave64, VMM off, 16368 MiB.

## HIP, llama-bench

Binary: PrismML llama.cpp, branch `prism`, commit `ba8becbe83fc7026ead9775f9f9696b576f64417`, version `0.7.0-dev (build 1, commit ba8becb)`. HIP, `--offload-arch=gfx900`.

One repetition. Flash attention on. KV cache f16. Batch 512. 8 threads. All layers on the GPU, split mode none.

| Test | tok/s |
| --- | ---: |
| pp32 | 35.99 |
| pp512 | 112.91 |
| tg128 | 19.86 |

The bench's own context is the prompt plus the 128 generated tokens, not a 65536 context. Wall time for the load and the three tests was about 22 seconds. After the process had run, that card held 7747207168 bytes (7.22 GiB). The other MI25 and the MI50 stayed at their idle residency, about 18 MB and 20 MB.

## HIP, one reply

Same binary, same card, same weights. `llama-cli`, reasoning effort medium, temp 1.0, top_k 20, top_p 0.95, min_p 0, `--no-mmproj`. Prompt: `What is 17*23?`

The reply was `391`. The client line reported prompt 13.4 tok/s and generation **19.9 tok/s**. The prompt is a handful of tokens, so that prompt rate is mostly startup. The generation rate matches tg128.

## Vulkan, same file, for scale

Not the same harness. This is the stock llama.cpp Vulkan server, 0.7.0-dev build 11946, on the other MI25 (PCI `0000:08:00.0`). Context 65536, f16 KV, batch 512, 8 threads, flash attention on, all layers on that one card.

| Measurement | Result |
| --- | --- |
| 31-token prompt | 21.10 tok/s (1.5 s) |
| 191-token reply (`17*23` → `391`) | 7.39 tok/s |
| A later ~342-token prompt | about 55 tok/s |
| Generation during that chat | 7.3 tok/s, steady |

During Vulkan generation the card was full. Edge about 61°C, junction about 71°C, HBM about 64°C, power around 188 W against a 170 W cap, shader clock about 1352 MHz of 1500. It was busy, not thermally folded. With a 65536 f16 cache the card held 11237 MiB of 16368 MiB. That context was not re-measured on the HIP binary. The HIP launcher still requests it, because the weights plus 4 GiB of KV fit in 16 GB on the Vulkan run.

Decode on HIP was about 2.7 times the Vulkan rate. The 512-token HIP prompt (112.9 tok/s) is the rocBLAS path. The Vulkan ~55 tok/s figure is a shorter prompt from a live server, so it is a direction, not a paired test.

## What was not run

- A second or third repetition.
- Context 65536 on the HIP binary.
- PTQ1_0 or PQ2_0.
- The MI50. It advertises packed integer dot and is a different arch. This binary does not contain gfx906 code.
- An 8 GB Vega 56 or Vega 64. Same ISA. The 7.22 GiB short-context footprint leaves little spare on 8 GB. Untested.
