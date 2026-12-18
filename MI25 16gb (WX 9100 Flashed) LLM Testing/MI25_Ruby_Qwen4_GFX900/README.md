# Qwen4-35B-A3B UD-Q4_K_XL on two MI25s

Ruby gfx900 speed test for Qwen4-35B-A3B UD-Q4_K_XL on two 16 GB Instinct MI25s (WX9100 vbios flashed)

| | |
|---|---|
| Cards | Two Instinct MI25, PCI `0000:0d:00.0` and `0000:08:00.0`, PCI ID `1002:6861`, 16368 MiB, gfx900, 64 compute units, wave 64 |
| Link | PCIe 3.0 x16 (8.0 GT/s) on separate switches. No GPU-to-GPU link. The row-split exchange is a host copy |
| CPU window | 256 MiB BAR on each MI25. Resizable BAR is off. HIP reports the full 16 GB |
| Power cap | 170 W on each card, read and printed, never changed |
| CPU | Xeon E5-2697 v4 |
| Ruby | gfx900 port, `v0.7-wave7-4-g1b1e933`, commit `1b1e93312ee39ae1cb068523daf5ef39dcbac8ff`, built for gfx900 |
| File | `Qwen4-35B-A3B-UD-Q4_K_XL`, both parts, 24719106144 + 11520258240 = 36239364384 bytes |
| SHA-256 | part 1 `df7f699db92f4950ec820c89925eb40d912ea6a4c3f0388610b37ffe8a9421e6`, part 2 `419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4` |
| MTP head | `mtp-Qwen4-35B-A3B-1207-Q8_0.gguf`, 915170816 bytes, SHA-256 `da9dd83a653cb3cc92aa60e8dee2feacc6ac3ea6204912f5480c2b093f8ae265` |
| Date | 2026-12-14 |

The Instinct MI50 in the same machine was left idle. Its power cap was not touched.

## Protocol

The run is `models/qwen4-35b-a3b/bench.sh` from that Ruby tree, the script that matches this `g9-gen`. Same session, same GGUF. The published headline is the mean of the three runs.

Before every timed command the runner waits until both MI25s are idle, sleeps 60 seconds, then waits until both junctions are at or below 40 °C. It prints the cap and the junction and does not change the cap. Upstream `bench.sh` watches the first card that exposes `gpu_busy_percent`. On this machine that card is the idle MI50, so the runner watches `0000:0d:00.0` and `0000:08:00.0` instead.

- llama.cpp: `llama-bench -m MODEL -ngl 99 -fa 1 -ot per_layer_token_embd=CPU -p 512 -n 128 -r 3`
- Ruby prefill, three times: `g9-gen MODEL --pp 512`. Each process prints three internal runs. The figure is run 2, which is what `bench.sh` keeps.
- Ruby decode, three times at `--mtp 0` and three times at `--mtp 1`: `g9-gen MODEL -p "The history of the Roman Empire" --temp 0 -n 128`

Two adaptations are required on these cards. `HIP_VISIBLE_DEVICES` selects the two MI25s, so the MI50 is not in the Ruby process. `G9_RSPLIT=0,1` puts half of every expert's rows on each card. One 16 GB card does not hold this file. `G9_KV_HOST` was left unset. A probe load at the default 4096-token context fit in VRAM: weights 12.8 GB + buffers 2.1 GB + KV 23 KiB a token, 15.0 of 17.1 GB free (most that fits: `--ctx 93184`). With the MTP head loaded the fit was weights 13.7 GB + KV 26 KiB a token, 15.9 of 17.1 GB free.

`g9-gen` logged a row split across both visible cards, 12.31 GB of weights on each, and 13.4 GB of 17.2 GB in use at context 4096. The 12-07 Q8_0 head was found next to the shards. Prefill and `--mtp 0` leave the draft depth at 0. `--mtp 1` uses depth 1, gap 4, draft vocab 65536.

## llama.cpp here is Vulkan

The upstream Qwen4 page compares Ruby with llama.cpp built for gfx906. This run used llama.cpp 1.1.1-dev, build `1579b0254` (12977), Vulkan RADV. Flash attention was on. The per-layer token embeddings stayed on the CPU, as in the script.

`-dev Vulkan1,Vulkan2` is a sweep on this llama-bench: it timed each MI25 alone. Those single-card rows are in the raw log (prefill about 142 tok/s, decode 11.86 tok/s). The comparison below is a second call in the same session, `-dev Vulkan1/Vulkan2`, default layer split, after the same idle-and-60-second rest. Vulkan1 and Vulkan2 are the two WX 9100 / Vega 10 devices. Vulkan3 is the MI50 and was not selected. ReBAR is off on both MI25s. During that call VRAM peaked at 12361 MiB on `0000:0d:00.0` and 11164 MiB on `0000:08:00.0`. The MI50 stayed at 20 MiB.

Those figures are a same-session comparison on these two GPUs. They are not the HIP baseline in the Ruby repository.

## Results

Junction on the timed lines was 16–26 °C. Cap 170 W on every line.

| | llama.cpp Vulkan, both cards | Ruby mean | Ruby / llama.cpp |
|---|--:|--:|--:|
| Decode, 128 tokens | 20.74 ± 0.12 tok/s | 98.4 tok/s | 4.74× |
| Decode with MTP depth 1 | 20.74 ± 0.12 tok/s | 125.2 tok/s | 6.04× |
| Prefill, 512 tokens | 601.48 ± 5.97 tok/s | 859.9 tok/s | 1.43× |

Ruby means:

- Decode 98.2 / 98.5 / 98.5 → 98.4
- Decode, MTP depth 1: 124.1 / 125.6 / 125.8 → 125.2
- Prefill 855.8 / 862.7 / 861.2 → 859.9

The prompt is 6 tokens. Each MTP depth 1 run decoded 128 tokens in 73 cycles, accepted 0.77 drafts a cycle (76.7 %), and produced 1.77 tokens a cycle. Temperature was 0, so the three runs match. llama.cpp's decode figure is the same `tg128` row for both decode lines. `llama-bench` does not run the MTP head.

Raw log: [bench/2026-12-14-mi25-q4.txt](bench/2026-12-14-mi25-q4.txt).

KLD was not run. That gate is `models/kld.sh`, a separate test.

## Other published Qwen4 numbers

These are different machines, files, or tests. They are not this run.

- Upstream gfx906 page, one MI50 32 GB, Ruby build `3a2578e`, 2026-12-05, this same `bench.sh`: Ruby decode 127.2 tok/s, MTP depth 1 160.9 tok/s, prefill 1807 tok/s, against HIP llama.cpp 59.9 and 1150.
- [vega-bench/ruby-gfx900](https://github.com/vega-bench/ruby-gfx900) Wave 7, commit `ced33b5`, two MI25s at 250 W with a 16 GiB BAR and host KV. That page's llama-benchy `tg128` is 134.5 ± 2.6 tok/s and its `pp2048` is 960.8 tok/s. The prompts, context, power cap, and BAR are not this `bench.sh` run.
