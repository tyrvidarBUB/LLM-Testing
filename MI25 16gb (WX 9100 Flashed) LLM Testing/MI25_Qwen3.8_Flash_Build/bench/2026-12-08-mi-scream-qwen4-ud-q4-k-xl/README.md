# Qwen4-35B-A3B UD-Q4_K_XL on two MI25s, mi-scream

Local evening of 2026-12-08 (UTC 2026-12-09). One run of `bench/bench.py` from [ken2425pm/mi-scream](https://github.com/ken2425pm/mi-scream) commit `25c8fdac7d8b59db7459e429cb86ab2e00c3ebaf`, against a server that had just finished loading. The raw tool output is [results.json](results.json). The image test was not run.

## What the bench measures

`bench.py` talks to a running OpenAI-compatible server. It does not start the engine. The texts come from a Strata checkout pinned at v0.2.9 (`c62d5e3a15b40ea51c96aae9e8d36928965f53ab`), so the prompts match the author's runs. This run used that commit. The tool says to run it once, on a freshly loaded engine, because the expert cache adapts and a second pass reads and writes faster. This pass was the first traffic after the load.

| Test | What it does | Number it keeps |
| --- | --- | --- |
| fresh | 12 new prompts, temperature 0, reasoning effort `low`, 300-token cap | all generated tokens / all decode time |
| edit | repeat a file with one small rename, 3 runs, reasoning off | mean of runs 2 and 3 |
| long | one cold read of 120,000 characters, then up to 200 tokens | read tok/s and write tok/s |
| medium | a conversation grows by 6k, 12k, 18k, 24k, 36k, 48k, and 72k characters | read tok/s of each new piece |
| image | a 96×96 two-colour PNG | not run; this server had no projector |

The script prints a column called `ours`. With this model id it selected `q4_k_xl`. That column is the author's 2× Tesla P100 Flash-Next UD-Q4_K_XL run from 16 Nov 2026, on a different model, before their 18 Nov switch. It is not a Qwen4 number and it is not an MI25 number. The table below does not use it. The JSON still records `"ours": "q4_k_xl"` because that is what the script wrote.

## Hardware and software

Same machine as the 2026-12-06 reports in this folder. Xeon E5-2697 v4, 18 cores / 36 threads, AVX2, no AVX-512. 8×16 GB ECC DDR4, about 126 GB. Two flashed Instinct MI25s (Radeon Pro WX 9100, Vega 10, gfx900, 16368 MiB, 170 W cap, 256 MB CPU-visible BAR). No XGMI. The Quadro P2000 is the display card and did not hold this model.

- PCI `0000:0d:00.0` (HIP 1) shares its PLX PEX 8747 Gen3 x16 uplink with the Instinct MI50. The MI50 was idle, about 21 MB, and was not running a model.
- PCI `0000:08:00.0` (HIP 2) shares the other uplink with the Quadro.
- The process mask was the two MI25s only. Inside that mask the engine's devices 0 and 1 are these two cards. `HSA_OVERRIDE_GFX_VERSION` was unset.
- Power caps were left at 170 W. The mi-scream README's 79.3 tok/s and 1,162 tok/s figures are at 125 W.
- Thirty-second samples during the run, highest sample on each card: `08:00.0` 66°C edge, 76°C junction, 72°C HBM, 177 W. `0d:00.0` 72°C edge, 80°C junction, 80°C HBM, 181 W. A sample can sit above the cap. Edge limit is 85°C, junction 105°C, HBM 95°C.

Engine `mi-scream` built `Q35=1` for gfx900 (`--offload-arch=gfx900`) with the TheRock ROCm 7.14 gfx900 stack. Binary sha256 `e23cb1979c2932c20b0eef38c0107d2eeba941968efc99e78630a07225ad3336`. The gfx906 ROCm tree was not on this process. Cards exchange sums through page-locked host memory. There is no peer path.

## Model and configuration

Unsloth `Qwen4-35B-A3B-UD-Q4_K_XL`, two shards, 24719106144 and 11520258240 bytes. The second shard is the host embedding table. Vision was off.

Load took 40.7 s. Context 786432, MTP K=4, lookup 15, one slot, batch 1, conversation cache 4000 MiB. Experts stayed on the cards (`FNX_EXPERT_RAM_GIB=0`). `FNX_ROWS_W=1`, `FNX_FOLD_ALL=1`, and `FNX_FOLD=7` were set, which is the README's fast pair. `FNX_P100_DMA=0`. On gfx900 the template's value of 1 hangs warmup. After warmup the engine reported 416 MiB free of 16368 MiB on each card, about 11.46 GiB of weights a card, of which 5.58 GiB are experts. Host RAM in use was about 42 GB once loaded.

## Results

Wall clock for the four tests was 3 minutes 3 seconds (20:56:26 to 20:59:29 local).

| Test | This run | Notes |
| --- | ---: | --- |
| fresh | 80.74 tok/s | 12 × 300 tokens, every prompt hit the cap. Per prompt 67.5–98.6. About 61% of draft tokens accepted. |
| edit py | 153.6 tok/s | runs 154.0, 153.7, 153.5. 1204 tokens. Mean of runs 2–3. |
| edit md | 163.0 tok/s | runs 162.9, 163.2, 162.8. 1226 tokens. Mean of runs 2–3. |
| long read | 1313.5 tok/s | 38844 tokens, none reused, 29.6 s |
| long write | 76.4 tok/s | 200 tokens |
| medium 6k | 1184 tok/s | 2027 new tokens in 1712 ms |
| medium 12k | 1293 tok/s | 3584 new tokens in 2772 ms |
| medium 18k | 1275 tok/s | 5257 new tokens in 4125 ms |
| medium 24k | 1270 tok/s | 7141 new tokens in 5622 ms |
| medium 36k | 1294 tok/s | 11079 new tokens in 8560 ms |
| medium 48k | 1237 tok/s | 14210 new tokens in 11486 ms |
| medium 72k | 1245 tok/s | 20241 new tokens in 16252 ms |

Fresh per-prompt tok/s, in order: 76.7, 92.4, 76.4, 98.6, 72.9, 91.2, 87.0, 72.3, 83.4, 67.5, 80.9, 80.9.

The edit runs are faster because lookup drafts hit. On the Python file, 1080 of 1169 draft tokens were accepted and 91 of 124 rounds used a lookup draft. On the markdown file, 1120 of 1166 draft tokens were accepted. Run 1 was already at the same speed as runs 2 and 3. Prompt reuse removed the prefill, and the prefill was about 1.1 s against about 7.5 s of writing.

Medium tok/s is the newly read tokens over the read time. The prefix was reused. The last turn was 65544 tokens in all, 45303 of them reused, and 20241 read.

## Beside the published MI25 figures

The mi-scream README, for this quant on 2× MI25 with `FNX_ROWS_W` and `FNX_FOLD_ALL`, lists decode **79.3 tok/s** and 4k prefill **1,162 tok/s**, both at 125 W. This box was at a 170 W cap.

Fresh writing here was 80.7 tok/s. That is the bench's 12-prompt aggregate at reasoning `low` and temperature 0, not a claim that the same probe produced 79.3. The long read here was 38,844 tokens at 1,314 tok/s. Their 1,162 tok/s is a 4k prefill. A longer read amortizes the start of the pass, so those two rates are not the same test.

`bench.py` would also have printed its P100 Flash-Next column next to these numbers (fresh 50.92, edit py 62.45, edit md 63.7, long read 794.6, long write 49.2). That column is a different model on different cards. It is recorded in the JSON and left out of the comparison above.

## Limitations

- One run, by the tool's own rule. A second pass on this same process would be faster and is not a repeat of this report.
- No image measurement. The server was started without a projector.
- No quality set was run with this pass. The upstream README's own check of this quant on 2× MI25 is GSM8K 409/500 and MMLU 406/500.
- The MI50 and the Quadro did not hold the model. The firewall was not opened. The server was left on localhost.
