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
