# Radeon VII × Qwen4-35B-A3B IQ3_XXS — head-depth test: can the 16 GB card host a head strong enough to neutralize DFlash2?
**Date:** 2026-12-20 (late) · **Card:** Radeon VII (gfx906, PCI 0000:08:00.0, 17,163,091,968 B, cap 250 W, idle 22 °C / 21 MB at start)
**Engine:** ruby-gfx906 **v2.1.3** (`9271139`) `g9-gen` offline copy (`build-v213`) · **Model:** `Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS` (15,537,914,144 B) + ngram shard (host mmap)
**Drafter:** `dflash2-foobarbif-q80.gguf`, 431,124,512 B, sha256 `1e439e77…704a` — same file as every other round
**Method:** `g9-gen`, greedy `--temp 0`, `G9_PCHUNK=1024`, n=1024 ctx 4096, the five FITQ prompts. Suite `run.sh` (= `~/ai/FITQ/scripts/suite4.sh`). Parity byte-compared against plain on every arm.

This closes the open thread left by the MI50 same-window A/B (`../../../MI50_Ruby_Qwen4_Q4_K_XL/bench/mtp-ab-2026-12-20/`, commit `ec5ff32`): *would a real depth-4 head on the VII neutralize DFlash2's +15…+48% over MTP, making "head strength — not card or quant — decides what the drafter is worth" airtight?*

## 0. Provenance & the head options the 16 GB card actually has
The MI50's MTP head is a **separate 915 MB Q8_0 file** (`mtp-Qwen4-35B-A3B-1207-Q8_0.gguf`, depth 4, gap 4, draft vocab 65536) the engine loads "next to the model". The VII's IQ3_XXS directory has no such file, so its MTP arms have been running the **built-in head** all along. The fit lines (ctx 4096) lay out every option the card has:

| head config | weights | most-that-fits | VRAM in use | verdict |
|---|--:|--:|--:|---|
| none (`--mtp 0`, plain & dflash arms) | 14.1 GB | `--ctx 36864` | 15.3 / 15.7 GB | fits |
| **built-in** (`--mtp 1..4`) | 14.6 GB | `--ctx 14336` | 15.9 GB | fits |
| **separate Q8_0 depth-4** (`--mtp-file`) | 15.0 GB | — | — | **REFUSED: needs 17.3 GB of 17.1 free, even at minimal ctx** |
| head + drafter together (server `--mtp --dflash`) | — | — | — | does not fit (18.0 GB, morning report) |

So the VII **cannot host the MI50's MTP configuration** — the separate depth-4 head is refused by the fit gate, and head+drafter (18.0 GB) does not fit either. The VII's DFlash2 is necessarily **drafter-only** (`--mtp 0 --dflash`), and its strongest head is the built-in one. That reframes the question: not "does a depth-4 head neutralize DFlash2" (impossible to test), but "does the *strongest head the 16 GB card can host* neutralize it".

## 1. Headline — the margin shrinks, but the drafter still wins

Decode tok/s, n=1024, ctx 4096, greedy, same session (parity 20/20 byte-identical to plain):

| workload | plain | built-in `--mtp 1` | `--mtp 2` | `--mtp 4` | **DFlash2 (drafter-only)** | dfl vs mtp4 | dfl vs mtp1 |
|---|--:|--:|--:|--:|--:|--:|--:|
| chat prose | 95.5 | 118.3 | 119.5 | 118.7 | 114.7 | −3.4% | −3.0% |
| code refactor | 92.7 | 130.7 | 144.6 | **145.4** | **167.1** | **+14.9%** | +27.9% |
| code edit (315 tok) | 93.1 | 136.5 | 182.4 | **183.8** | **203.9** | **+11.0%** | +49.4% |
| JSON structured | 93.6 | 133.6 | 160.4 | **161.2** | **177.7** | **+10.2%** | +33.0% |
| math word problem | 93.0 | 126.0 | 133.1 | **133.6** | **144.8** | **+8.4%** | +14.9% |

Accepted drafts/cycle (MTP head: `--mtp 1` fixed; `--mtp 2/4` via SpecCtl, see §3 — DFlash2: drafter):

| workload | mtp1 acc (tok/cyc) | mtp2≡mtp4 acc (tok/cyc) | dflash drafted/acc |
|---|--:|--:|--:|
| chat | 0.66 (1.66) | 0.68 (1.68) | 2.22 / 1.13 |
| code | 0.89 (1.89) | 1.40 (2.40) | 3.97 / 2.85 |
| edit | 0.96 (1.96) | 2.32 (3.32) | 5.28 / 4.25 |
| json | 0.91 (1.91) | 1.88 (2.88) | 4.01 / 3.09 |
| math | 0.81 (1.81) | 1.11 (2.11) | 3.04 / 1.99 |

**The built-in head at `--mtp 2/4` is a genuinely stronger baseline than `--mtp 1`** (code 145 vs 131, edit 184 vs 137, json 161 vs 134, math 134 vs 126) — and against it, DFlash2's margin over the head **shrinks from +15…+48% to +8…+15%** on the machine-flavoured workloads. It is **not neutralized**: the drafter still wins every machine workload, and still loses prose (chat −3.4%, where the verify cost buys nothing). The `--mtp 1` column reproduces suite3 within ±1% (code 130.7 vs 130.9, edit 136.5 vs 137.0, dfl deltas +27.9/+49.4/+33.0/+14.9 vs +27.9/+48.5/+32.4/+15.1).

## 2. Why `--mtp 2` and `--mtp 4` are identical (the mechanism)
`spec_ctl.h` — the speculative controller, **on by default for Qwen4 at `--mtp >= 2`**:
- `--mtp 1`: controller **off** (`dmax >= 2` gates it), fixed depth 1, no lookup.
- `--mtp 2/4`: controller **on** — adaptive depth that "starts at 1; goes to **2** while the running acceptance of the first draft ≥ 0.85 (`G9_SPEC_UP`), back to 1 below 0.75" (an EMA, 1/16 smoothing), **plus n-gram lookup drafts** (k=3, gated at 0.4 acceptance, up to NL=4 drafts when they agree with the head's draft 0).

The depth ceiling is **hardcoded to 2** (`if (depth == 1 && a0 >= up) depth = 2;`) — `--mtp 4` does not raise it; `dmax ≥ 2` only switches the controller on. Hence the identical histograms for mtp2 and mtp4 on every workload, and the bins at 3–4 accepted (lookup cycles, which draft up to NL=4). **The VII has no true depth-4 head** — "depth 4" on the built-in head is really SpecCtl's depth-2 + lookup.

## 3. The ramp: why a short run looks like depth 1
The controller's EMA and the lookup gate need **hundreds of cycles** to engage. Controlled re-runs on the code prompt:

| run | cycles | tok/cyc | histogram (accepted 0,1,2,3,4…) |
|---|--:|--:|---|
| `--mtp 4`, n=32 (first smoke test) | 18 | 1.78 | 4 14 0 0 0… |
| `--mtp 4`, n=256 | 145 | 1.77 | 37 104 4 0 0… |
| `--mtp 4`, n=1024 (this suite) | 428 | **2.40** | 59 174 177 2 16… |

At n=32 the first-draft acceptance (78%) never crossed the 0.85 up-threshold, so the controller stayed at depth 1 and lookup never engaged — the smoke test's "effectively depth-1" reading was a **ramp artifact**, not the head's nature. The full n=1024 run is the steady state. (This is why the suite runs n=1024, matching suite3.)

## 4. Synthesis with the MI50 A/B — the spectrum, honestly framed
| card | head the card can host | DFlash2 arm | DFlash2 vs that head |
|---|---|---|--:|
| VII 16 GB | built-in, `--mtp 1` (depth 1) | drafter-only | **+15…+48%** (suite3) |
| VII 16 GB | built-in, `--mtp 2/4` (SpecCtl depth-2 + lookup) | drafter-only | **+8…+15%** (this suite) |
| MI50 32 GB | separate Q8_0 depth-4 | head+drafter+DraftSwitch | **−2.5…+3.6%** (`ec5ff32`) |

The direction is consistent — **the stronger the head a card can host, the smaller the drafter's contribution** — but the two cards' "DFlash2" arms are different configurations (VII: drafter-only, the only thing that fits; MI50: head+drafter+switch), so this is a spectrum of *trends*, not one pure variable. What is airtight:

- On the VII, the drafter-only mechanism **beats the strongest head the 16 GB card can host** on every machine workload (+8…+15%), because the built-in head — even with SpecCtl's adaptive depth + lookup — accepts fewer tokens/cycle (1.40–2.32) than the drafter (1.99–4.25).
- On the MI50, the separate Q8_0 depth-4 head is strong enough that **adding the drafter on top of it adds ~nothing** (the switch blends to ≈ head-only).
- The 16 GB card **cannot host** the head that neutralizes the drafter (fit gate refuses it; head+drafter is 18.0 GB). So on the VII the drafter's advantage is structural, not an artifact of a weak baseline — it survives the strongest head available.

**Answer to the original consensus** ("DFlash2 is far more productive on the 16 GB IQ3_XXS"): the VII's gains are real and survive the strongest hostable head, but they are **smaller than the depth-1 comparison suggested** (+8…+15%, not +15…+48%), and they exist *because* 16 GB forces a weaker head. It is not that DFlash2 is intrinsically more productive on the small card — it is that the small card cannot host a head strong enough to make the drafter redundant. On the 32 GB card the same drafter file does ~nothing.

## 5. Caveats & not measured
- **Configuration mismatch across cards:** VII DFlash2 = drafter-only; MI50 DFlash2 = head+drafter+switch. A pure MI50 drafter-only arm (`--mtp 0 --dflash` on the server) was not measured, so "would the MI50's drafter-only also beat its head?" is open.
- **No true depth-4 head on the VII** — the built-in head's SpecCtl ceiling is depth 2; the separate Q8_0 depth-4 head does not fit. The "depth-4 neutralizes DFlash2" hypothesis can only be tested on the 32 GB card, where it is already answered (~0%).
- **Population:** answer tokens (g9-gen, no thinking) vs the MI50's reasoning tokens — different token populations, as in every cross-card comparison here.
- Single pass per arm; the mtp1 column reproduces suite3 within ±1%, so the deltas are stable, but ±3% cells (chat) are noise-adjacent.

## 6. Verdict
**The open thread is closed, with a correction to the "airtight" framing.** The VII cannot host the MI50's depth-4 head (fit gate: 17.3 > 17.1 GB), and its built-in head — the strongest the 16 GB card has — tops out at SpecCtl depth-2 + lookup. Against that stronger baseline DFlash2's margin shrinks from +15…+48% to **+8…+15%** on machine workloads, but the drafter **still wins** — it is not neutralized on 16 GB. Full neutralization (~0%) requires the 32 GB separate Q8_0 head. So head strength does decide the drafter's value, monotonically (depth-1 → +15…+48%, SpecCtl depth-2 → +8…+15%, separate depth-4 → ~0%), but the 16 GB card's head is not strong enough to close the gap — the drafter remains the better speculative mechanism there. Parity 20/20, thermals cool (66 °C max / 146 W of 250 W), VRAM 15.3–15.9 of 17.2 GB.

## Artifacts
- `run.sh` — the suite (= `~/ai/FITQ/scripts/suite4.sh`); `console.log` — full transcript
- `logs/` + `outputs/` — every run's engine log + greedy reply: `{chat,code,edit,json,math}-{plain,mtp1,mtp2,mtp4,dfl}`
- `mtp-stats.txt` — the per-arm MTP depth lines with accepted-count histograms; `parity.txt` — 20/20 byte-identical
- `env.txt` (head-option fit lines), `telemetry.csv` + `tel.py` (junction/power/VRAM @ 5 s)