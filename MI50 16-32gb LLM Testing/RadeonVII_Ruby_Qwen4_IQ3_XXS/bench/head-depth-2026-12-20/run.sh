#!/bin/bash
# Suite 4 — Radeon VII head-depth test (2026-12-20 late).
# Closes the open thread from the MI50 MTP-only-vs-DFlash2 A/B (ec5ff32):
# would a real depth-4 head neutralize the VII's DFlash2 +15..+48%?
#
# Findings so far (smoke-tested before this suite):
#   - the MI50's separate depth-4 Q8_0 head does NOT fit the VII: fit gate
#     refuses (needs 17.3 GB of 17.1 free, minimal ctx) — weights 15.0 GB.
#   - the VII's built-in head accepts --mtp 4 but is effectively depth-1:
#     n=32 smoke histogram "4 14 0 0 0 0 0 0" — zero cycles accepted 2+.
# This suite measures the built-in head's depth ladder (1/2/4) across all five
# FITQ workloads, same-session, next to plain and pure-DFlash2, so the
# "effectively depth-1" claim rests on ~500 cycles per workload, not 18.
#
# SAFETY: only ever touches the Radeon VII (KFD device_id 26287, PCI 08:00.0).
# The MI50 (26273) serves the agent and is off limits.
set -uo pipefail
HERE=~/ai/FITQ
LOG=$HERE/logs/s4
P=$HERE/scripts
mkdir -p "$LOG"
BIN=$HERE/engines/ruby-fitq/build-v213/bin/g9-gen
M=$HERE/models/qwen4-iq3xxs/Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf
D=$HERE/downloads/dflash2-foobarbif-q80.gguf
VII_PCI=0000:08:00.0

unset HSA_OVERRIDE_GFX_VERSION ROCR_VISIBLE_DEVICES G9_RSPLIT
ROCM=~/ai/rocm-gfx906/root/opt/rocm/core-10.0
export ROCM_PATH="$ROCM" HIP_PATH="$ROCM"
export LD_LIBRARY_PATH="$ROCM/lib:$ROCM/lib/llvm/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export ROCBLAS_TENSILE_LIBPATH="$ROCM/lib/rocblas/library"

# --- find the VII among KFD nodes (device_id 26287; MI50 is 26273, WX9100 26721)
vii_hip() {
  local i=0 name d
  local nodes=()
  for d in /sys/class/kfd/kfd/topology/nodes/*; do
    [[ -f "$d/properties" ]] || continue
    name=$(basename "$d"); [[ "$name" =~ ^[0-9]+$ ]] && nodes+=("$name")
  done
  IFS=$'\n' nodes=($(printf '%s\n' "${nodes[@]}" | sort -n)); unset IFS
  for name in "${nodes[@]}"; do
    d=/sys/class/kfd/kfd/topology/nodes/$name
    local simd dev
    simd=$(awk '/simd_count/{print $2}' "$d/properties")
    dev=$(awk '/device_id/{print $2}' "$d/properties")
    [[ "$simd" == 0 ]] && continue
    if [[ "$dev" == 26287 ]]; then echo "$i"; return 0; fi
    i=$((i+1))
  done
  echo "VII not found" >&2; return 1
}
HIP=$(vii_hip) || exit 1
export HIP_VISIBLE_DEVICES=$HIP

# --- guards: the card we found must be the idle VII, never the serving MI50
vused=$(cat /sys/bus/pci/devices/$VII_PCI/mem_info_vram_used 2>/dev/null || echo 0)
vtot=$(cat /sys/bus/pci/devices/$VII_PCI/mem_info_vram_total 2>/dev/null || echo 0)
if [[ "$vused" -gt 1073741824 || "$vtot" != 17163091968 ]]; then
  echo "REFUSING: VII PCI $VII_PCI looks wrong (used=$vused total=$vtot)" >&2
  exit 1
fi
if [[ ! -x "$BIN" || ! -f "$M" || ! -f "$D" ]]; then
  echo "REFUSING: missing binary/model/drafter" >&2; exit 1
fi

# --- telemetry sampler (junction / PPT / VRAM every 5 s)
cat > "$LOG/tel.py" <<'PYEOF'
import sys, time, glob
out, pci = sys.argv[1], sys.argv[2]
hw = glob.glob(f"/sys/bus/pci/devices/{pci}/hwmon/hwmon*")[0]
def rd(p):
    try: return int(open(p).read().strip())
    except Exception: return 0
jt = None
for t in sorted(glob.glob(hw + "/temp*_input")):
    try:
        if open(t[:-6] + "_label").read().strip() == "junction": jt = t
    except Exception: pass
with open(out, "w") as fh:
    fh.write("epoch,junction_c,power_w,vram_used_bytes\n")
    while True:
        fh.write(f"{time.time():.0f},{rd(jt)//1000 if jt else ''},{rd(hw+'/power1_input')//1000},"
                 f"{rd(f'/sys/bus/pci/devices/{pci}/mem_info_vram_used')}\n")
        fh.flush()
        time.sleep(5)
PYEOF
python3 "$LOG/tel.py" "$LOG/telemetry.csv" "$VII_PCI" &
TEL=$!
trap 'kill $TEL 2>/dev/null' EXIT

run() { # tag prompt n ctx [g9-gen args...]
  local tag=$1 p=$2 n=$3 ctx=$4; shift 4
  echo "-- $tag $(date -Is)"
  G9_PCHUNK=1024 "$BIN" "$M" -f "$p" -n "$n" --ctx "$ctx" --temp 0 "$@" \
    > "$LOG/$tag.txt" 2> "$LOG/$tag.log"
  local rc=$?
  echo "   rc=$rc $(grep -oE '(prefill|decode) [0-9]+ tokens [0-9.]+ s \([0-9.]+ tok/s\)' "$LOG/$tag.log" | tr '\n' ' ')"
  return $rc
}

echo "== suite4 start $(date -Is) | VII at HIP $HIP, VRAM used ${vused} B"
{
  echo "date: $(date -Is)"
  echo "HIP_VISIBLE_DEVICES: $HIP (KFD device_id 26287 = Radeon VII, PCI $VII_PCI)"
  echo "engine: $BIN (ruby-gfx906 v2.1.3 copy, build-v213)"
  echo "model: $M ($(stat -c %s "$M") B)"
  echo "drafter: $D ($(stat -c %s "$D") B)"
  echo "VII VRAM idle: used=$vused total=$vtot"
  echo "head options (fit lines, ctx 4096):"
  echo "  no head (plain/dfl): weights 14.1 GB, most-that-fits --ctx 36864"
  echo "  built-in head (--mtp 1..4): weights 14.6 GB, most-that-fits --ctx 14336"
  echo "  separate Q8_0 depth-4 head (--mtp-file): REFUSED, needs 17.3 of 17.1 GB free"
} > "$LOG/env.txt" 2>&1
cat "$LOG/env.txt"

echo "== head-depth ladder x workloads n=1024 ctx4096 $(date -Is)"
for p in chat code edit json math; do
  run $p-plain "$P/${p}_prompt.txt" 1024 4096 --mtp 0
  run $p-mtp1  "$P/${p}_prompt.txt" 1024 4096 --mtp 1
  run $p-mtp2  "$P/${p}_prompt.txt" 1024 4096 --mtp 2
  run $p-mtp4  "$P/${p}_prompt.txt" 1024 4096 --mtp 4
  run $p-dfl   "$P/${p}_prompt.txt" 1024 4096 --mtp 0 --dflash "$D"
done
{ for p in chat code edit json math; do
    for m in mtp1 mtp2 mtp4 dfl; do
      cmp -s "$LOG/$p-plain.txt" "$LOG/$p-$m.txt" && echo "$p $m parity: OK" || echo "$p $m parity: DIFF"
    done
  done; } | tee "$LOG/parity.txt"

echo "== mtp stats per arm (histograms) =="
for p in chat code edit json math; do
  for m in mtp1 mtp2 mtp4; do
    grep -h "mtp depth" "$LOG/$p-$m.log" | sed "s/^/$p-$m: /"
  done
done | tee "$LOG/mtp-stats.txt"

kill $TEL 2>/dev/null; wait $TEL 2>/dev/null
echo "== suite4 done $(date -Is)"