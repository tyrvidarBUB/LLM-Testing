# Operator material

Everything in the parent folder was written by `strata bench run` and is byte-identical to what the
runner produced. Re-check it with:

```sh
cd ~/ai/strata-mi50/terminal
.venv/bin/python strata.py bench report <this folder>
```

This subfolder holds what the runner cannot see, plus the two scripts that produced the run.

| File | What it is |
| --- | --- |
| `ANALYSIS.md` | Read of the run: what the numbers say, what they do not settle. |
| `runner.log` | The runner's console output: per-request lines, the three concurrency rounds, the final summary, exit code 0. Home paths rewritten to `~`. |
| `gpu-samples.tsv` | Sysfs hwmon samples from the MI50 (PCI `0000:10:00.0`) every 2 s across the whole run: edge, junction and HBM temperature in m°C, power in µW, sCLK in Hz, VRAM bytes used. |
| `engine-request-lines.log` | The engine's own line for each of the 34 benchmark requests, with the cache statistics block it prints after each one. The runner started no engine, so it captured no `engine.log`; this is the substitute. |
| `engine-load-excerpt.log` | The load block of the engine that served the run (started 2026-12-20 17:32:26 local): arena size, expert cache slots, KV streaming, PCIe probe, warnings. |
| `run-bench.sh`, `monitor.sh` | The exact commands. `run-bench.sh` is the runner invocation with all operator metadata flags; `monitor.sh` is the 2 s sampler. |

Both logs were taken from the machine's own files with the home directory rewritten to `~` throughout, and
the runner scrubbed `outputs.jsonl`, `results.json` and its own `README.md`. Neither the API key nor a
username, host name or absolute home path appears anywhere in this folder.
