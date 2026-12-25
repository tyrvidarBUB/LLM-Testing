# MI25×2 row split — Qwen4-35B-A3B UD-Q4_K_XL serving on tyrvidarmi25 (2026-12-23)

Qwen4-35B-A3B UD-Q4_K_XL on two 16 GB Instinct MI25s (WX9100 VBIOS flashed,
gfx900) in a second machine, run as a Ruby **row split** (`G9_RSPLIT=0,1`)
serving stack — chat page + OpenAI-compatible API on the house LAN — with
host KV, ctx 65536, and MTP depth 6 auto. First bench of the box after its
2026-12-23 bring-up.

## Machine

| | |
|---|---|
| Host | `tyrvidarmi25` (LAN address redacted), Linux Mint 27 (kernel 7.0.0-56-generic) |
| CPU | AMD Ryzen 7 3700X (8c/16t, Zen 2, AVX2 — no AVX-512) | *Note B350-f Motherboard, 3.0 PCIE 8x & PCIE 4x sadly on the split but clearly not a bottleneck*
| RAM | 15 GB (host KV is 0.9 GB a slot at ctx 65536 — comfortable) |
| Cards | Two Instinct MI25, PCI `0000:0b:00.0` and `0000:0e:00.0`, PCI ID `1002:6861`, 16 GB HBM2, gfx900, WX9100 VBIOS flashed |
| Display card | Radeon WX7100 (`06:00.0`, gfx803) — **not enumerated by kfd/ROCm**; never an LLM device. `rocminfo` lists exactly the two MI25s, so `HIP_VISIBLE_DEVICES=0,1` |
| ROCm | Custom SDK copied from `tyrvidarai`: `_rocm_sdk_devel` runtime subset (lib/share/libexec/etc) + `_rocm_sdk_libraries_gfx900` (tensile rocBLAS kernels for gfx900, 182 files). `ldd` on `g9-server`: 0 unresolved |

These are the same two MI25s as the Dec-14 speed run in this folder; they
left `tyrvidarai` (Xeon E5-2697 v4, 126 GB RAM) for this box (Ryzen 7 3700X,
15 GB RAM) on 2026-12-21.

## Model

| | |
|---|---|
| File | `Qwen4-35B-A3B-UD-Q4_K_XL`, both parts, 24719106144 + 11520258240 = 36239364384 bytes |
| Revision | **2026-12-07 upload** — part 1 SHA-256 `df7f699db92f4950ec820c89925eb40d912ea6a4c3f0388610b37ffe8a9421e6`, the same file the Dec-14 speed run used. (The engine's `manifest.json` pins the 12-04 upload, part 1 `c70ce391…`; the user chose the 12-07 file, which their own benchmarks validated.) |
| SHA-256 | part 2 `419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4` (same in both revisions) |
| MTP head | `mtp-Qwen4-35B-A3B-1207-Q8_0.gguf`, 915170816 bytes, SHA-256 `da9dd83a653cb3cc92aa60e8dee2feacc6ac3ea6204912f5480c2b093f8ae265` |
| mmproj | `mmproj-Qwen4-35B-A3B-BF16.gguf`, 902822144 bytes, SHA-256 `db3ccef727493272bd338ca87a3e186caaf5fe442118de1c561f7e07ac15a70e`, CPU backend |

Transferred over the LAN from `tyrvidarai` (rsync); sizes verified on arrival.

## Engine and fit

Ruby gfx900, **Dec-17 build** of `g9-server` copied from `tyrvidarai` (exact
commit not recorded; the run-script header dates it to v2.1.1 + G0ldd1
9f68dec, one commit past v2.1.1). Launch config: `G9_RSPLIT=0,1` (half of
every layer's heads and of every expert's rows on each card, exchange via
host copy — the MI25s have a 256 MB CPU window), `G9_KV_HOST=1`, `--ctx
65536`, `--mtp auto --mtp-file`, `--mmproj` (CPU), 1 slot, alias
`qwen4-35b-a3b-ud-q4_k_xl`.

From the startup log (MTP auto):

- MTP: **depth 6** (auto: the head file's 3, raised), gap 4, draft vocab
  65536, controller off
- fit: weights 13.7 GB + buffers 3.2 GB + KV 1 KiB a token × 65536 tokens =
  **17.0 of 17.1 GB free**; engine reports most that fits: **`--ctx 250880`**
- weights: 555 matrices + 325 arrays, 12.31 GB on the device per card,
  27.6–31.1 s; MTP head 0.47 GB
- host KV: 0.9 GB host RAM a slot (65536 ctx), VRAM ring 4096 rows
- VRAM **14.9 of 17.2 GB in use** per card; warm-up prefill 2.31 s; ready
  ~75 s from cold start

With `--mtp 0` (head found but depth 0): weights 12.8 GB, most-that-fits
jumps to ctx 1560576, VRAM 14.2 of 17.2 GB.

## Protocol

- Harness: `bench-ruby-split-q4kxl.py` — the metrics-delta style used by the
  KB records: `llamacpp:prompt_tokens_total / llamacpp:prompt_seconds_total`
  for prefill, `llamacpp:tokens_predicted_total /
  llamacpp:tokens_predicted_seconds_total` for decode. Random sentinel
  appended to each prompt so the prefix cache cannot zero the delta; prompts
  built from repo docs (~4k / ~16k tokens), verified against `/tokenize`,
  temperature 0.
- Run from `tyrvidarai` against the box's chat-UI proxy (LAN address and
  port redacted for this public repo) in front of the loopback engine. The
  rates come from engine-side counters, so the proxy hop does not enter the
  figures.
- Three timed rounds of `--pp 4096 --tg 128` (plus one warm-up probe,
  excluded from the means), one `--pp 16384 --tg 8`, one `--pp 512 --tg 128
  --par 4`.
- MTP-off comparison: the same server restarted with `--mtp 0`, two rounds
  of `--pp 512 --tg 128`, then the MTP-auto stack restored and re-smoked.
- The box was idle for the bench (the Docker build image pull/compile had
  finished earlier; load average at bench time was the model load itself).
- **Power cap and junction temperatures are not readable** via sysfs on
  these flashed cards (`power1_cap` reads 0, no `temp1_input`) — unlike the
  Dec-14 record, this run has no cap/temperature tracking.

## Results

| Probe | Run 1 | Run 2 | Run 3 | Mean |
|---|--:|--:|--:|--:|
| Prefill 4096 (tok/s) | 1288.1 | 1287.7 | 1286.6 | **1287.5** |
| Decode 128, MTP depth 6 (tok/s) | 162.4 | 159.9 | 159.6 | **160.6** |

| Other probes | Result |
|---|--:|
| Prefill 16384 | 1277.6 tok/s — flat vs 4k |
| Prefill 512 (MTP-off rounds) | 1082.6 / 1260.1 tok/s |
| Decode 128, **MTP off** | 108.5 / 110.3 → **109.4 tok/s** |
| MTP gain (depth 6 vs off) | **+47 %** |
| 4 concurrent × 128 (SLOTS=1) | 129.3 tok/s aggregate — queueing, not parallel decode |
| Smoke `17*23` | 391 PASS, 194.6 tok/s burst |

Prefill is flat from 4k to 16k (1287.5 → 1277.6), i.e. no attention
bottleneck shows at 16k on this row split with host KV.

## Comparisons

vs the **Dec-14 speed run** (same two MI25s, `tyrvidarai`, older engine
`v0.7-wave7` era, `g9-gen` harness, 170 W cap, KV in VRAM at ctx 4096):

| | Dec-14 | This run | Δ |
|---|--:|--:|--:|
| Decode | 98.4 | 109.4 (MTP off) | **+11 %** |
| Decode + MTP | 125.2 (depth 1) | 160.6 (depth 6) | **+28 %** |
| Prefill @512 | 859.9 | 1082.6–1260.1 | +26…+47 % |

Different harness (`g9-gen` vs metrics-delta server probes) and KV placement,
so treat the deltas as indicative, not exact.

vs the **Dec-21 MI50 16 + Radeon VII layer split** (v2.2.0, q8_0 KV, MTP
depth 4, same harness family):

| | MI50+VII layer split | MI25×2 row split | Ratio |
|---|--:|--:|--:|
| Prefill @4k | 1949–2040 | 1287.5 | 63–66 % |
| Decode | 168–171 | 160.6 | 94–96 % |

The gfx900 pair loses ground on prefill (older ISA) but decode is nearly on
par — and this stack also serves chat + API + vision, not a bare bench.

## Serving

- Chat page and API on the box's LAN address (redacted for this public
  repo): the chat UI proxies an OpenAI-compatible `/v1` — no API key, and
  ufw restricts the serving port to the house subnet only · model id
  `qwen4-35b-a3b-ud-q4_k_xl`
- The engine itself stays loopback by design; the UI process proxies
  `/v1`, `/health`, `/metrics`, `/tokenize`.
- The model is a reasoner: responses carry `reasoning_content` before
  `content`.
- Raise the context with `CTX=` in the run script — the engine says 250880
  fits with the head (host KV would grow to ~3.4 GB a slot; untested here
  against the 15 GB RAM ceiling).

## A/B: latest engine (`c013e63`) — same day, after the record above

The latest engine (branch `gfx900-mi25` HEAD `c013e63`, Wave 11 / v2.2.1
sync) was built on the box in the repo's ROCm 6.3.4 container
(`mi25-kit/Dockerfile.build`, 198/198 targets) and benchmarked against the
Dec-17 production build with the same harness, model, and machine.

**It cannot run natively.** The container build links ROCm 6.3.4 sonames
(`librocblas.so.4`, `libamdhip64.so.6`, `libgomp.so.1`); the custom Strata
SDK on this box is 6.4-generation (`.so.5` / `.so.7`). The Dec-17 binary,
built against that SDK, is the only one that runs natively. The latest engine
runs via the container (`~/run-ruby-qwen4-mi25-docker.sh`, adapted from
`mi25-kit/run-ruby-docker.sh` without the TTY flag); the image's rocBLAS
does carry gfx900 tensile kernels (128 files, flat layout).

| Config | Prefill @4k | Prefill @16k | Decode 128 |
|---|--:|--:|--:|
| **Dec-17 native, `G9_RSPLIT=0,1` (production)** | **1287.5** | 1277.6 | **160.6** |
| Latest, container, `G9_RSPLIT=0,1` | 1250.3 | 953.1 | 162.6 |
| Latest, container, `G9_SPLIT=1,0` (layer split, K=23 auto) | 1153.7 | **1429.7** | 103.0 |

- Latest + RSPLIT: decode ties (+1.2 %, noise), 4k prefill ties (runs 2–3:
  1281.2; run 1 was 1188.6 warm-up), but **16k prefill regresses −25 %**
  (953.1 vs 1277.6).
- Latest + layer split (the manifest's pick for this machine): 16k prefill
  is the best figure seen on this box (**+12 %** vs production), but decode
  **collapses −37 %** (103.0) — per-layer cross-card traffic is hostile on
  the MI25s' 256 MB CPU window, which is exactly what the row split exists
  to avoid (same reason the `tyrvidarai` run script uses `G9_RSPLIT`).
- Smoke `17*23=391` PASS on both latest configs; ready times ~40–75 s.

**Verdict: production stays on the Dec-17 native row-split build.** The
latest engine offers no win anywhere on this machine for the interactive
profile (decode is the binding metric); its layer-split 16k-prefill edge is
a niche trade (−37 % decode) and is available on demand via
`G9_SPLIT=1,0 ~/run-ruby-qwen4-mi25-docker.sh`. Raw logs:
`run-2026-12-23/rounds-v221.txt`, `probes-v221.txt`,
`rounds-v221-split.txt`, `probes-v221-split.txt`.

## Caveats

- The engine is the Dec-17 binary; a latest-engine (`c013e63`, Wave 11 /
  v2.2.1) Docker build was prepared on the box the same day but not
  benchmarked here.
- SLOTS=1: the 4-concurrent figure is queueing throughput.
- No power/thermal telemetry on the flashed cards (sysfs reads 0/empty).
- One warm-up probe (prefill 1199.2, decode 157.2) ran before the timed
  rounds and is excluded from the means; it is in the raw logs.

## Contents

- `run-2026-12-23/probe-run0.txt` — warm-up probe (excluded from means)
- `run-2026-12-23/rounds.txt` — the three timed rounds
- `run-2026-12-23/probes.txt` — 16k prefill + parallel-4
- `run-2026-12-23/mtp-off.txt` — the MTP-off rounds
- `run-2026-12-23/server-fit-mtp-auto.log` — startup fit/MTP/VRAM lines (MTP auto)
- `run-2026-12-23/server-fit-mtp-off.log` — same for the `--mtp 0` run
