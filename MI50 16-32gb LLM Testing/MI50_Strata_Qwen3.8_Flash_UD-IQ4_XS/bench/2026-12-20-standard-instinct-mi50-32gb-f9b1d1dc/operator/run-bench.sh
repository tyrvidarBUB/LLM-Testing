#!/bin/bash
# Strata standard benchmark (protocol strata-qwen38-thinking-v1-draft.1) with the optional
# concurrency stage, against the MI50 UD-IQ4_XS engine that is already serving on 127.0.0.1:<port>.
set -u
STAGE=~/ai/bench-deep-20261220
cd ~/ai/strata-mi50/terminal || exit 1
export STRATA_API_KEY="$(cat ~/ai/strata-api-key)"

~/ai/strata-mi50/.venv/bin/python strata.py bench run \
  --url http://127.0.0.1:<port> \
  --suite standard-v1 \
  --optional-concurrency \
  --track custom \
  --quantization UD-IQ4_XS \
  --track-notes 'VlDubr strata-mi50 branch mi50 d9b4e048, engine 0.1.72, gfx906 source build. One Instinct MI50 32GB, HIP 0, PCI 0000:10:00.0, 225 W cap, no layer split. Unsloth UD-IQ4_XS, MTP spec 4 (spec-min-p 0.5), int8 KV, kv-resident 32768, ple-io ram (table not memlocked), expert-cache auto, prefill auto, conversation cache 0, pool-workers 17. CPU vision reader is loaded; this suite is text. STRATA_HIP_PROMPT_F16=1, STRATA_ARENA_MMAP=0, STRATA_ROUTE_TAIL_SKIP=0. The engine was already up and serving an OpenCode agent (the person running this benchmark); the runner did not start it and the model was not reloaded.' \
  --background 'One OpenCode agent session sharing this same single-slot engine, including the benchmark client itself. Cinnamon on X11 composited on the Quadro P2000. Two MI25s idle and hold no model.' \
  --build-options 'gfx906 source build, ROCm 10.0.0 HIP runtime, STRATA_HIP_PROMPT_F16=1, STRATA_ARENA_MMAP=0, STRATA_ROUTE_TAIL_SKIP=0, gfx906 default speed switches on (ATTN_MERGE_V2, GFX906_ATTN_QUERY_SWIZZLE, GFX906_ATTN_REDUCE12, VERIFY_QDEDUP, GR_NORM_FAST)' \
  --output human 2>&1 | tee "$STAGE/runner.log"
# the runner wrote its canonical folder under ./bench-results; remember where
ls -1dt ~/ai/strata-mi50/terminal/bench-results/*/ 2>/dev/null | head -1 > "$STAGE/OUT_DIR"
code=${PIPESTATUS[0]}
date -u +%Y-%m-%dT%H:%M:%SZ > "$STAGE/RUNNER_DONE"
echo "runner exit code: $code" | tee -a "$STAGE/runner.log"
exit "$code"
#!/bin/bash
# Sample the MI50 (PCI 0000:10:00.0, hwmon under it) every 2 s while the benchmark runs.
# Columns are ISO time, edge mC, junction mC, HBM mC, power uW, sclk Hz, VRAM used bytes.
HW=/sys/class/hwmon/hwmon2
DRM=/sys/class/drm/card1/device
OUT=~/ai/bench-deep-20261220/gpu-samples.tsv
echo -e "utc\tedge_mC\tjunction_mC\thbm_mC\tpower_uW\tsclk_hz\tvram_used" > "$OUT"
end=$(( $(date +%s) + 3600 ))
while [ "$(date +%s)" -lt "$end" ]; do
  u=$(cat "$DRM/mem_info_vram_used" 2>/dev/null)
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    "$(cat $HW/temp1_input 2>/dev/null)" \
    "$(cat $HW/temp2_input 2>/dev/null)" \
    "$(cat $HW/temp3_input 2>/dev/null)" \
    "$(cat $HW/power1_input 2>/dev/null)" \
    "$(cat $HW/freq1_input 2>/dev/null)" \
    "$u" >> "$OUT"
  # stop early once the runner has finished and 60 s have passed
  if [ -f ~/ai/bench-deep-20261220/RUNNER_DONE ]; then
    sleep 60
    break
  fi
  sleep 2
done
