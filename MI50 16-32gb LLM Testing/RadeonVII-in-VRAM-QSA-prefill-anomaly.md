# GitHub issue draft — G0ldd1/ruby-gfx906

**Title:**

```
In-VRAM QSA prefill collapses at large context on gfx906 (Radeon VII 16 GB); host-KV unaffected — bug or expected?
```

**Body:**

---

Hi! I've been tinkering with Qwen4-35B-A3B on a **single 16 GB card** as an experiment and ran into something I couldn't find documented. Sorry in advance if this is already known or expected — I checked the known-issues list (#24) and the docs but didn't see it, and I'd rather ask than assume. Happy to close this if it's intended behavior.

**TL;DR:** On a Radeon VII (gfx906, 16 GB), in-VRAM QSA prefill is fast at small context but collapses ~4–5× as context grows toward the in-VRAM fit ceiling. Host-KV (`G9_KV_HOST=1`) is unaffected (~700 tok/s at every context). The same card does fast in-VRAM prefill under llama.cpp, and the same weights are fast in host-KV / at small ctx / in decode — so this looks like an in-VRAM QSA prefill effect at large context, **not** a hardware fault.

## Setup

- **GPU:** single Radeon VII 16 GB (gfx906, `1002:66af`). *(Aside: this particular card is a MI50 with a Radeon VII VBIOS flashed on; I ruled out the VBIOS as a cause — see below.)*
- **Engine:** ruby-gfx906 **v2.1.2** (`g9-server`); behavior is identical on **v2.1.3**.
- **Model:** `Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS` — the only Qwen4 quant that fits 16 GB (IQ4_XS / Q4_K_XL / Q5_K_XL shard-1 are all > 16 GB).
- **Flags:** `--ctx <N> --kv q8_0 --mtp 0 --slots 1`. In-VRAM = default; host-KV = `G9_KV_HOST=1`.
- **Prompt:** a constant ~2,623-token prompt for the whole sweep, so only `--ctx` varies.
- Prefill rates read from the server's own `/metrics` counters (`prompt_tokens_total` / `prompt_seconds_total`).

## Observation — in-VRAM prefill vs allocated context

| allocated ctx | in-VRAM prefill (tok/s) |
|---|---|
| 4,096  | 842 |
| 8,192  | 841 |
| 16,384 | 792 |
| 32,768 | 704 |
| 40,960 | 584 |
| **47,104** | **177** |

- In-VRAM is fine (≥ 704) up to ~32k, then **falls off a cliff right at the in-VRAM fit ceiling** — 47,104 is the largest context that fits (q8_0 KV, mtp0) on this 16 GB card, and that's exactly where prefill collapses.
- **Host-KV stays ~700 tok/s at every context** (measured 702 @ 4,096 and 700–719 @ 47,104).
- **Prompt length is irrelevant:** 2,623 vs 6,577-token prompts both give ~177 at ctx 47,104.
- **Decode is flat** (~91–94 tok/s) at every ctx, including 47,104.

So the differentiator is the *combination* of in-VRAM + large allocated ctx. My guess is VRAM pressure: as the in-VRAM KV cache grows toward the ceiling it squeezes the QSA working set, and host-KV is immune because the KV lives in pinned host RAM. But I'm not certain — hence the question.

## Cross-test with llama.cpp (same card, same model)

To check whether the card itself is capable of fast in-VRAM prefill:

- **llama.cpp v1.2.0 (`7b923e6`)**, gfx906 build, same Radeon VII, same IQ3_XXS model, `-ngl 99 -ctk q8_0 -ctv q8_0 -fa auto`, ctx 4096 in-VRAM: **666 tok/s** prompt eval.
- So the card does fast in-VRAM prefill fine under a different engine (dense attention, no QSA).
- *Caveat:* llama.cpp can't run ctx 47,104 in-VRAM with this model (dense KV wouldn't fit 16 GB), so the large-ctx cross-engine cell isn't testable there.

## What I ruled out (so this isn't a hardware complaint)

- **Thermal:** cool-start re-run reproduced 175/177/177; the junction hit 88 °C during a *fast* host-KV run without slowing it.
- **Power / clocks:** sampled sclk/mclk/power/junction during an in-VRAM vs a host-KV 8k prefill — in-VRAM 177 ran **141 W / 66 °C** (sclk 1780, mclk 993); host-KV 719 ran **171 W / 72 °C** (sclk 1748, mclk 975). Cap is 250 W, throttle 110 °C. Neither mode is near the cap, both hit full sclk + full mclk (1000 MHz = full HBM2), and the *slower* mode draws *less* power.
- **VBIOS swap:** the VBIOS is identical in both runs (only `G9_KV_HOST` flips), so it can't cause a gap that appears only with that flag.
- **Prompt length:** 2,623 vs 6,577 tok both ~177 at ctx 47,104.
- **The IQ3 quant:** the same IQ3_XXS weights are fast in host-KV (~700), fast in-VRAM at small ctx (842 — my fastest figure), and decode is flat at every ctx. Only in-VRAM *prefill* at large ctx collapses.
- **Version:** v2.1.3 behaves the same (178/179/180 @ 47,104).
- For contrast, a MI25 (gfx900) shows no in-VRAM-vs-host gap.

## Repro

```bash
# in-VRAM, at the ceiling -> ~177 tok/s prefill
g9-server Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf \
  --ctx 47104 --kv q8_0 --mtp 0 --slots 1

# same, host-KV -> ~700 tok/s
G9_KV_HOST=1 g9-server ... --ctx 47104 --kv q8_0 --mtp 0 --slots 1

# same, small ctx -> ~842 tok/s
g9-server ... --ctx 4096 --kv q8_0 --mtp 0 --slots 1
```

I have the harness scripts (server launch + metrics-delta prefill measurement + the llama.cpp comparison) and am happy to paste or share them if useful.

## Practical impact

Narrow, at least for my setup: in-VRAM is fast up to ~32k ctx, and 64k needs host-KV anyway on 16 GB (which is fast). So it mainly affects the 40k–48k in-VRAM band.

## Question

Is this **expected** behavior for QSA on gfx906 (e.g., a known VRAM-pressure / large-KV interaction), or is it a **bug** worth tracking? Apologies again if it's already been reported — I couldn't find it in #24 or the docs. Thanks for the great engine!

---

<!--
NOTES (not part of the issue):
- Draft issue for G0ldd1/ruby-gfx906, parked here under the GFX906/MI50 folder for record.
- gh is authenticated, so it can be posted with `gh issue create -R G0ldd1/ruby-gfx906` or by
  copy/pasting the title+body above into the web UI.
- You're already known to G0ldd1 (you commented on #24).
-->
