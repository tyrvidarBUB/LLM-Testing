# Run `f9b1d1dc` in depth

The parent folder is the runner's own output and re-validates as `complete`. This file is the read of
it: what the numbers say, what the card did while they were measured, and what the run does not settle.

* Protocol `strata-qwen38-thinking-v1-draft.1`, run `20261220T234537Z-f9b1d1dc`, started 2026-12-20T23:45:37Z.
* Required suite 245.9 s, optional concurrency stage 120.7 s, 366.6 s of measurement in total.
* 34 requests sent (1 warm-up + 21 required + 12 concurrency), **0 failed, 0 timed out, 0 skipped, sanity 12 of 12**.
* 105,311 input tokens and 10,788 generated tokens across those 34 requests.
* This is the deepest run the protocol defines, and the first on this card that includes the optional
  concurrency stage.

| Case | Prompt tok/s | Decode tok/s | TTFT s | First answer s | Capped |
| --- | --- | --- | --- | --- | --- |
| short | n/a | 53.8 (51.6-55.5) | 1.18 (1.09-1.20) | 2.93 (2.39-3.47) | 0/3 |
| prompt-4k | 635.4 (632.8-637.2) | 55.3 (54.8-56.8) | 6.48 (6.46-6.50) | 11.03 (9.67-11.27) | 2/3 |
| prompt-16k | 783.9 (783.8-786.5) | 55.5 (52.8-55.7) | 20.95 (20.88-20.96) | 26.03 (25.56-26.50) | 3/3 |

## The engine had the card to itself

The server runs one slot (`total_slots` 1), so nothing can decode beside a measured request. The engine
log confirms there was no queue-jumping either: `operator/engine-request-lines.log` holds exactly the 34
benchmark requests in runner order, and **no other request is inside the block**. The request before it
(58,724 prompt tokens) and the first one after it (61,785 tokens) are this machine's own OpenCode agent
session — the agent that ran the benchmark. That session queued behind the suite rather than sharing the
card with it; the request it issued the moment the suite finished needed 88.3 s to read 61,785 tokens.

So the self-hosting situation cost nothing in interference. What it did cost is two protocol conditions,
both recorded: `extensions.started_engine` is `false` and `server_requests_before_run` is 25. The engine
was about 20 minutes old, warm, and had already answered 25 requests; the model was never reloaded. The
last section compares against a run that did start a fresh engine, and the gap is a few percent.

## Nothing was inflated by prefix reuse

Every one of the 34 requests reports `cached_tokens` 0 in `results.json`, and the engine agrees line by
line: `prompt 4093 tokens = 0 reused + 4093 read`, `prompt 16387 tokens = 0 reused + 16387 read`. The
4,093-token prompt went out three times and the 16,387-token prompt three times; each was prefilled in
full. That is the launcher's `--conversation-cache-mib 0` doing what it says, and it is why the runner
found a shared prefix of only 47-55 tokens (the chat template). For this card as configured, the shared
protocol caveat "the cache was not emptied between requests" does not apply: these are cold-prefill rates.

## Prefill: long prompts are 23 % cheaper per token

* 4k: 635.4 tok/s (spread 4.4). 16k: 783.9 tok/s (spread 2.7). The long prompt runs **23 % faster per token**.
* Repeatability is very high: the three 16k prefills took 20.835 s, 20.906 s and 20.903 s for the same 16,387 tokens.
* Reason: `--prefill auto` lets the engine take chunks up to 32,768 tokens, so a 16k prompt is a run of
  full chunks, while a 4k prompt ends in a partial chunk and the whole request still pays the fixed
  per-request cost of about 1.1 s. That fixed cost is the entire explanation of the short case: 77 tokens
  at ~67 tok/s is 1.1 s of prefill, which is why the protocol does not report a prompt rate for it.
* For an agent on this card: a cold 16k context is 21 s of prefill, and once you are in the long-prompt
  regime each extra 1,000 tokens costs about 1.28 s, not the 1.57 s the 4k number suggests.

## Decode: output length sets the rate, context barely does

Decode across all 34 requests spanned 47.1 to 70.0 tok/s, and the split is by how long the request talked,
not by how much it had read.

| Group | Decode tok/s |
| --- | --- |
| Requests that ran to the 512-token cap (continuous reasoning) | 50.2-58.5 |
| Sanity checks that answered in 39-205 tokens | 48.6-70.0 |
| Warm-up, first request after ~20 min idle | 47.1 |

The draft statistics make this concrete: **5,998 drafts accepted of 9,089 proposed (66.0 %)** across the
run. Short decisive answers ride accepted drafts (I4: 39 tokens at 69.7 tok/s, T4: 78 tokens at 70.0
tok/s), while the long reasoning requests accepted 278 of 384 drafts on a 16k prompt and settled at 55
tok/s. Context depth is nearly free at these sizes: the 16k sanity checks decoded at 57.8 and 60.6 tok/s
against 61.4 and 64.6 tok/s at 4k.

Two engine counters say why the 32 GB card is not paging at 16k:

* **KV streaming: 96.4-99.7 % of block reads hit VRAM, median 99.5 %** (int8 KV, `--kv-resident 32768`).
  In absolute terms a 16k request read 145-149 MiB from RAM and a 4k request 44-54 MiB — about 1 % of the
  KV traffic, and it costs nothing measurable in the decode rate.
* **Decode expert cache hit 83.3-95.6 % of lookups, median 92.9 %** (10,638 of 24,576 ranked slots, 43.3 %
  coverage, 23.99 GiB in VRAM; the rest of the experts stay in RAM beside the 26.8 GiB n-gram table). On
  the performance requests specifically it held 92.0-94.1 %.

With thinking on at `reasoning_effort` xhigh, **5 of the 9 performance requests were still reasoning when
they hit the 512-token cap** — 2 of 3 at 4k and 3 of 3 at 16k. A truncated request has no answer time,
which is why the 16k first-answer row shows n=2 and the 4k row n=3 (r2 finished its answer at 505 tokens,
9.67 s in). That is a property of the profile, not of this card: at a 512-token cap the protocol measures
how fast the model reasons, not whether it gets to the answer.

## Concurrency: with one slot, the queue is the whole result

The optional stage released four 78-token requests (cap 512, seeds 1-12) simultaneously, three rounds, and
waited for each whole round.

| Round | Wall s | Output tokens | Aggregate tok/s | Failed |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 39.90 | 1,947 | 48.8 | 0 |
| 2 | 39.95 | 1,945 | 48.7 | 0 |
| 3 | 40.74 | 1,928 | 47.3 | 0 |

Read this as a capacity measurement, not as parallel decoding. The server has one slot, so a round is four
turns end to end and the round time is their sum.

* **Aggregate throughput 47.3-48.8 tok/s is 88-90 % of the ~54 tok/s single-stream rate.** The handover
  between queued clients costs 10-12 %; nothing is shared inside a step.
* **Per-request decode is untouched**: 50.2-61.9 tok/s, the same band as the solo performance requests.
* **Latency is what moves.** First-token time across the 12 clients ran from **1.25 s to 32.08 s**. In
  every round one client started at once, then waited about 10-12 s, 21-23 s and 31-32 s for the others:
  strict first-come service, no fairness. Three of the 12 clients (r1-c1, r2-c2, r3-c2) waited over 31 s
  and still reached the cap inside the round.
* The wait is bounded by the cap: one turn costs 512 tokens at ~55 tok/s, about 9.5 s, so at most three
  turns, about 30 s, can stand in front of you. 7 of 12 hit the cap, 5 finished early.

Practical reading: on this server "four clients at once" is a 3x latency story with flat throughput, not a
throughput story. Anything above one stream needs a server built with more slots or batched decoding; it
is a configuration property, not a limit of the MI50 or of UD-IQ4_XS.

## What the card did while this ran

`operator/gpu-samples.tsv`, sysfs hwmon of PCI `0000:10:00.0`, one sample every 2 s. The 225 W cap was
read back as 225.0 W and never changed.

| Window | Edge | Junction | HBM | Power max | Power avg | sCLK max |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Required suite, 23:45:37-23:49:43Z | 65 °C | **95 °C** | 67 °C | 282 W | 166 W | 1723 MHz |
| Concurrency stage, to 23:51:44Z | 58 °C | 79 °C | 62 °C | 241 W | 145 W | 1722 MHz |

* Junction critical is 100 °C and HBM critical is 94 °C. Per-minute junction maxima through the required
  suite: 63, 85, 89, 93, **95** °C, falling back to 79 °C during the concurrency stage.
* The card started warm — junction 66 °C before the model hashing, because the engine had been serving
  this agent for ~20 minutes. No cool-down was applied.
* Peak power sample 282 W sits above the 225 W cap: a 2 s sysfs sample of a transient, the same effect the
  2026-12-06 report recorded at 276 W. The average is a calm 166 W.
* **VRAM was pinned at 31.47 GiB of 32.0 throughout**, which is the design point: the model, MTP draft
  head, KV resident set and expert cache fill the card and the remaining experts stay in RAM.
* No throttling event, no ECC or page error, and no request failed or timed out.

95 °C at five minutes of 16k-heavy work is the number to watch on this card: 5 °C from critical, with the
junction still climbing when the suite ended. The 2026-12-06 run, working the same suite from a cold load,
peaked at 99 °C junction and 72 °C HBM, so this run is in family rather than hotter.

## Same card, same quant, same protocol, two weeks apart

`2026-12-06-standard-1x-mi50-ud-iq4_xs-752bfc43`, currently filed under
`MI25 16gb (WX 9100 Flashed) LLM Testing/MI25_Qwen3.8_Flash_Build/bench/`, is the same machine, the same
card, the same quant, the same engine build (0.1.72, `d9b4e048`) and the same protocol. It started a fresh
engine; it did not run the concurrency stage.

| Metric | 2026-12-06 | 2026-12-20 | Change |
| --- | --- | --- | --- |
| Decode, short | 56.4 (55.6-59.3) | 53.8 (51.6-55.5) | -4.6 % |
| Decode, 4k | 54.5 (51.9-57.6) | 55.3 (54.8-56.8) | +1.5 % |
| Decode, 16k | 52.5 (50.2-52.9) | 55.5 (52.8-55.7) | +5.7 % |
| Prompt, 4k | 631.7 (627.9-633.6) | 635.4 (632.8-637.2) | +0.6 % |
| Prompt, 16k | 782.2 (781.0-786.8) | 783.9 (783.8-786.5) | +0.2 % |
| TTFT, short / 4k / 16k | 1.16 / 6.53 / 21.01 s | 1.18 / 6.48 / 20.95 s | +1.7 % / -0.8 % / -0.3 % |
| Sanity | 12 of 12 | 12 of 12 | — |
| Optional concurrency | not run | 3 rounds, 47.3-48.8 tok/s aggregate | new |
| Engine start | runner started it, cold load | already serving, 25 requests in | — |

Two weeks, one warm start versus one cold start, and every rate lands within a few percent. Prefill is
reproducible to half a percent, which is the useful result: the 2026-12-06 numbers are a usable baseline
for this card, and a warm engine is not what sets them.

## What this run does not settle

* **One slot.** The concurrency stage measures queueing on a single-slot server. A server with four slots
  is a different configuration and a different run.
* **Three rounds of the optional stage, one pass of everything else.** No A/B, no repeat-run variance
  estimate beyond the three performance repetitions.
* **The engine's own options are unreadable from a live server.** `kv_cache`, `expert_cache`, `offloading`,
  `prefill`, `mtp`, `calibration` and `experimental_options` are `null` in `results.json`, each with the
  runner's reason in `missing`. The launcher's flags are in the track notes, and the engine's own load
  lines are in `operator/engine-load-excerpt.log`.
* **`build_kind` says `release`.** The runner infers it from a `.git` directory beside its terminal folder.
  The binary is the gfx906 source build of `d9b4e048`. Same mislabel as the 2026-12-06 folder.
* **No revisions pinned**: quantization repository, source model and tokenizer revisions are `null`
  (`--model-revision`, `--source-revision` and `--tokenizer-revision` were not passed; the pack has no
  immutable revision to read). The three GGUF SHA-256s and the expert-profile hash are recorded.
* **Ambient temperature is not controlled**, only the 225 W cap. Junction numbers between runs are
  comparable but not normalized.
* Text only. The CPU vision reader was loaded and idle; the suite sends no pictures.
