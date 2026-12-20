# Inkling 2 Mini on one Radeon VII

Ruby gfx906 speed test for Inkling 2 Mini GSQ-RCO IQ3_S on one real 16 GB Radeon VII.

| | |
|---|---|
| Card | AMD Radeon VII, PCI `0000:08:00.0`, 16368 MiB, gfx906, wave 64 |
| Power cap | 250 W, read and printed, never changed |
| CPU | Xeon E5-2697 v4 |
| Ruby | v2.1.0, commit `588a71aae8687a5f1b337c681fc223dcf2facafa` |
| File | `Inkling-2-Mini-GSQ-RCO-IQ3_S.gguf`, 11425259648 bytes |
| SHA-256 | `8a3515374c3cd9b65a1677b17e805bb1e32df8e98756e5f0d2fe1837d62aa4cb` |
| Date | 2026-12-14 |

This is the card itself. No VRAM limit was applied to a larger GPU. The Instinct MI50 in the same machine was left idle.

## Protocol

The run is `models/inkling-2-mini/bench.sh` from that Ruby commit, the script that matches this `g9-gen`. Same session, same GGUF. Upstream's headline table is a results page generated from `bench/results.csv`. The Inkling Mini speed procedure is the model `bench.sh`, and the published headline number is the mean of its three runs.

Before every run the script waits until the GPU is idle, sleeps 60 seconds, then waits until the junction is at or below 40 °C. It prints the cap and the junction and does not change the cap.

- llama.cpp: `llama-bench -m MODEL -ngl 99 -fa 1 -p 1556 -n 128 -r 3`
- Ruby decode, three times: `g9-gen MODEL -p "The history of the Roman Empire" --temp 0 -n 128`
- Ruby prefill, three times: `g9-gen` on the script's 1,556-token prompt, `--temp 0 -n 8`

UD-Q4_K_XL is the file in the upstream headline (17.6 GB). It does not fit this 16 GB card, so it was not loaded. IQ3_S is the quant Ruby documents for one 16 GB card.

`g9-gen` logged one ROCm device: AMD Radeon VII, gfx906, 16368 MiB. Cool-down used that same card. On a machine with more than one AMD GPU the script otherwise watches the first card that exposes `gpu_busy_percent`.

## llama.cpp here is Vulkan

The upstream Inkling page compares Ruby with llama.cpp built for gfx906 (`-DGGML_HIP=ON -DGPU_TARGETS=gfx906`). This run did not have that binary. llama.cpp is 1.1.1-dev, build 12977, commit `1579b0254`, Vulkan RADV, and the only visible Vulkan device was AMD Radeon VII (RADV VEGA20). ReBAR is off on this card. Those figures are a same-session comparison on this GPU. They are not the HIP baseline in the Ruby repository.

## Results

Junction on the timed lines was 20–25 °C. Cap 250 W on every line.

| | llama.cpp Vulkan | Ruby mean | Ruby / llama.cpp |
|---|--:|--:|--:|
| Decode, 128 tokens | 34.37 ± 0.38 tok/s | 77.5 tok/s | 2.26× |
| Prefill, 1,556 tokens | 537.89 ± 3.78 tok/s | 230.1 tok/s | 0.43× |

Ruby means:

- Decode 77.7 / 77.6 / 77.3 → 77.5
- Prefill 230.4 / 230.1 / 229.7 → 230.1

Raw script output: [bench/2026-12-14-radeon-vii-iq3s.txt](bench/2026-12-14-radeon-vii-iq3s.txt).

KLD was not run. That gate is `models/kld.sh`, a separate test.

## 2026-12-19 update — v2.1.2 stability & decline check

Re-ran the model on **v2.1.2** (`f286a32`, the build `run-ruby-inkling-iq3s.sh`
pins) to answer one question: does Inkling show the same prefill/decode decline
Qwen4 IQ3_XXS showed on this card (in-VRAM QSA prefill collapse at large allocated
ctx — 842 → 177 tok/s at its 47,104 ceiling)?

**No.** Metrics-delta harness (same lineage as the Qwen4 reports), server default
ctx 32,768 / f16 KV / mtp 0:

| | result |
|---|---|
| sanity | PASS (`17*23` → `391`, finish stop) |
| ladder | prefill 247–260 tok/s flat 2.6k → 26k prompt; decode 80.1 → 68.8 (depth curve) |
| prefix cache | 2,667 / 2,668 reused; 0.5 s vs 10.9 s |
| 5-min sustain | prefill 257.0 → 257.0, decode 73.66 → 73.81; junction max 101 °C (throttle 110), power avg 136 / max 198 W |
| long decode | 4,096 tok @ 73.6 avg — no in-sequence drift; deterministic output |
| **ctx sweep** | **prefill 256.3–257.7 tok/s flat across ctx 4,096 → 73,728 (the fit ceiling); decode 73.7–74.3.** 98,304 refused by the fit check (clean error, not a crash) |

The Qwen4 collapse mechanisms — in-VRAM QSA at large ctx, and the MTP1 chunk
auto-shrink — are both absent from Inkling2's `inkling2_loop` architecture (no
QSA, no MTP head, hybrid 32 KiB/token KV). Full write-up, sweep table, and
vs-12-14-baseline comparison: [bench/REPORT-2026-12-19-v2.1.2.md](bench/REPORT-2026-12-19-v2.1.2.md);
artifacts in [bench/2026-12-19-v2.1.2-stability/](bench/2026-12-19-v2.1.2-stability/).
SHA-256 re-verified byte-identical to the 12-14 record.

## Other published Inkling numbers

These are different machines, files, or builds. They are not this run.

- Upstream headline, 2026-12-04, commit `740df2a`, UD-Q4_K_XL on a 32 GB MI50 at 190 W: Ruby decode 84.1 tok/s (runs 83.5 / 84.4 / 84.4) against HIP llama.cpp 28.09; prefill 691.1 (681.2 / 697.7 / 694.4) against 444.64.
- An earlier IQ3_S decode of 78.1 tok/s was a 32 GB MI50 at 190 W on a development build, not this VII and not v2.1.0.
