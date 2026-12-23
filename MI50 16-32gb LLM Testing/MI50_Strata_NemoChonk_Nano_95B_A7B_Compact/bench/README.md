# Benchmark runs — NemoChonk-Nano-95B-A7B-Compact on MI50 gfx906

Raw logs and summaries for the runs described in the [main README](../README.md). Organized by stage.
All runs: 1× Instinct MI50 32 GB (gfx906), Strata 0.2.40 `ncx`, ROCm 10.0 (TheRock gfx906),
`ROCR_VISIBLE_DEVICES=0`. Dates 2026-12-22 … 2026-12-23.

| dir | what it holds | headline |
|---|---|---|
| `baseline/` | preserved-baseline run: `prefill_4k.log` (82.7), `prefill_16k.log` (82.6), `decode1024.log` (35.47), `vram_samples.txt` (~30.2 GiB), `mtp_spec2.log` (original MTP ×0.95), `BASELINE.md`, `build-logs/` | prefill 82.7 / decode 35.4 |
| `phase2-step1-fdot2/` | step-1 ABBA (`abba_summary.txt`: 82.7→91.1) + `abba_*.log`, greedy-parity logs (`parity_*`, `gr_base.*`) | prefill +10.1 % |
| `phase2-step2-grouped/` | step-2 ABBA (`abba2_summary.txt`: 82.7→352.9) + `abba2_*.log`, `grouped_prefill_summary.txt`, `gr_grouped.*`/`gr_fdot2.*` (48/48 parity), `grpref_*.log`, sdot4 rejection (`sdot4_*`: 330 tok/s, 0/48) | prefill 4.27× |
| `option3-strided-scan/` | per-phase profile (`prof_phases.log`, `prof_scan1.log`), strided ABBA (`abba_scan1_*.log`: 353.5→423.5), `scan_parity/` (256/256 greedy), `golden_scan0|1/corpus.bin` (logit parity, top-1 4095/4096), `prefill16k_scan0|1.log` (352.5→426.5) | prefill +19.8 % (16K +21 %) |
| `mtp-retest/` | `mtp_retest.log` — MTP re-tested post-GEMM | ×0.96, still a loss |

Notes:
- `golden_scan0|1/corpus.bin` are the raw per-position top-64 logit dumps (teacher-forced 4K corpus,
  4096 positions) behind the 99.98 % top-1 parity figure.
- `scan_parity/*.ids` are the generated-token sequences for the 256/256 greedy-parity sweep (4 prompts ×
  gen 64, scan0 vs scan1, identical env).
- The ABBA `*_summary.txt` files are the parsed A/B rates; the `*.log` files are the full run output.