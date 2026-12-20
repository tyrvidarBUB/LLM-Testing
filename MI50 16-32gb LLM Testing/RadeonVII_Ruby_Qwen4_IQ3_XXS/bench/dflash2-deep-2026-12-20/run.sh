#!/bin/bash
# Suite 3 — Radeon VII DFlash2 deep re-run (2026-12-20 evening).
# Thorough re-measurement of the VII + IQ3_XXS + DFlash2 setup, mirroring the
# MI50 dflash2-deep round (LLM-Testing, 2026-12-20): same-session three-way
# (plain / MTP1 / DFlash2) across the five FITQ workloads, prefill/decode
# ladder (plain vs dflash tap-feed cost), long decode + 16k steady state,
# determinism, width/knob sweep, 5-min sustain loop, suite-wide telemetry.
# Greedy (--temp 0), G9_PCHUNK=1024. Artifacts: logs/s3/.
#
# SAFETY: this script must only ever touch the Radeon VII (KFD device_id 26287,
# PCI 0000:08:00.0). The MI50 (26273) serves the agent and is off limits.
set -uo pipefail
HERE=~/ai/FITQ
LOG=$HERE/logs/s3
P=$HERE/scripts
mkdir -p "$LOG/prompts"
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
  echo "REFUSING: VII PCI $VII_PCI looks wrong (used=$vused total=$vtot) — is something already on the card?" >&2
  exit 1
fi
if [[ ! -x "$BIN" || ! -f "$M" || ! -f "$D" ]]; then
  echo "REFUSING: missing binary/model/drafter" >&2; exit 1
fi

# --- telemetry sampler (junction / PPT / VRAM every 5 s, whole suite)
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

echo "== suite3 start $(date -Is) | VII at HIP $HIP, VRAM used ${vused} B"
{
  echo "date: $(date -Is)"
  echo "HIP_VISIBLE_DEVICES: $HIP (KFD device_id 26287 = Radeon VII, PCI $VII_PCI)"
  echo "engine: $BIN (ruby-gfx906 v2.1.3 copy, build-v213)"
  echo "model: $M ($(stat -c %s "$M") B)"
  echo "drafter: $D ($(stat -c %s "$D") B)"
  echo "drafter sha256: $(sha256sum "$D" | cut -d' ' -f1)"
  echo "VII VRAM idle: used=$vused total=$vtot"
  echo "VII junction idle: $(cat /sys/bus/pci/devices/$VII_PCI/hwmon/hwmon5/temp2_input) mC, cap $(cat /sys/bus/pci/devices/$VII_PCI/hwmon/hwmon5/power1_cap) uW"
  echo "RAM: $(free -g | awk '/Mem:/{print "total "$2" GiB, available "$7" GiB"}')"
} > "$LOG/env.txt" 2>&1
cat "$LOG/env.txt"

echo "== gates $(date -Is)"
run gate-checkn  "$P/code_prompt.txt" 64 4096 --mtp 0 --check-n
run gate-checkpf "$P/code_prompt.txt" 1  4096 --check-pf
grep -h 'check-' "$LOG/gate-checkn.log" "$LOG/gate-checkpf.log"

echo "== workloads three-way n=1024 ctx4096 $(date -Is)"
for p in chat code edit json math; do
  run $p-plain "$P/${p}_prompt.txt" 1024 4096 --mtp 0
  run $p-mtp1  "$P/${p}_prompt.txt" 1024 4096 --mtp 1
  run $p-dfl   "$P/${p}_prompt.txt" 1024 4096 --mtp 0 --dflash "$D"
done
{ for p in chat code edit json math; do
    cmp -s "$LOG/$p-plain.txt" "$LOG/$p-mtp1.txt" && echo "$p mtp1 parity: OK" || echo "$p mtp1 parity: DIFF"
    cmp -s "$LOG/$p-plain.txt" "$LOG/$p-dfl.txt"  && echo "$p dfl parity: OK"  || echo "$p dfl parity: DIFF"
  done; } | tee "$LOG/parity-workloads.txt"

echo "== ladder plain-vs-dflash n=1024 ctx32768 $(date -Is)"
python3 - "$LOG/prompts" <<'PYEOF'
import sys, os
d = sys.argv[1]
BASE = ("The history of the Roman Empire began in the valley of the Tiber "
        "and grew through monarchy, republic, and principate into the "
        "largest state the western world had yet seen, its laws, roads, "
        "and latin outlasting the empire that spread them. ")
CPT = 4.6
for n, tgt, tag in [(800001, 2600, "2k6"), (800002, 6500, "6k5"),
                    (800003, 13000, "13k"), (800004, 26000, "26k")]:
    chars = int(tgt * CPT)
    reps = max(1, chars // len(BASE))
    with open(os.path.join(d, f"lad-{tag}.txt"), "w") as fh:
        fh.write(f"{n} " + BASE * reps)
PYEOF
for rung in 2k6 6k5 13k 26k; do
  run lad-$rung-plain "$LOG/prompts/lad-$rung.txt" 1024 32768 --mtp 0
  run lad-$rung-dfl   "$LOG/prompts/lad-$rung.txt" 1024 32768 --mtp 0 --dflash "$D"
done

echo "== long decode n=4096 ctx8192 $(date -Is)"
run long-plain "$P/code_prompt.txt" 4096 8192 --mtp 0
run long-mtp1  "$P/code_prompt.txt" 4096 8192 --mtp 1
run long-dfl   "$P/code_prompt.txt" 4096 8192 --mtp 0 --dflash "$D"

echo "== determinism n=256 $(date -Is)"
for m in plain mtp1 dfl; do
  case $m in
    plain) args=(--mtp 0) ;;
    mtp1)  args=(--mtp 1) ;;
    dfl)   args=(--mtp 0 --dflash "$D") ;;
  esac
  run det-$m-a "$P/code_prompt.txt" 256 4096 "${args[@]}"
  run det-$m-b "$P/code_prompt.txt" 256 4096 "${args[@]}"
  cmp -s "$LOG/det-$m-a.txt" "$LOG/det-$m-b.txt" && echo "$m determinism: OK" || echo "$m determinism: DIFF"
done | tee "$LOG/parity-det.txt"

echo "== width + knob sweep n=256 $(date -Is)"
for w in 1 2 3 4 5 6 7; do
  echo "-- wid-$w $(date -Is)"
  G9_PCHUNK=1024 G9_DFLASH_W=$w "$BIN" "$M" -f "$P/code_prompt.txt" -n 256 --ctx 4096 \
    --temp 0 --mtp 0 --dflash "$D" > "$LOG/wid-$w.txt" 2> "$LOG/wid-$w.log"
  echo "   rc=$? $(grep -oE 'decode [0-9]+ tokens [0-9.]+ s \([0-9.]+ tok/s\)' "$LOG/wid-$w.log" | tail -1)"
done
run wid-adaptive "$P/code_prompt.txt" 256 4096 --mtp 0 --dflash "$D"
echo "-- wid-lookup0 $(date -Is)"
G9_PCHUNK=1024 G9_DFLASH_LOOKUP=0 "$BIN" "$M" -f "$P/code_prompt.txt" -n 256 --ctx 4096 \
  --temp 0 --mtp 0 --dflash "$D" > "$LOG/wid-lookup0.txt" 2> "$LOG/wid-lookup0.log"
echo "   rc=$? $(grep -oE 'decode [0-9]+ tokens [0-9.]+ s \([0-9.]+ tok/s\)' "$LOG/wid-lookup0.log" | tail -1)"

echo "== steady 16k decode ctx32768 $(date -Is)"
run steady16k "$P/code_prompt.txt" 16384 32768 --mtp 0 --dflash "$D"

echo "== sustain 5 min n=512 dflash $(date -Is)"
: > "$LOG/sustain.csv"; : > "$LOG/sustain-acc.txt"
end=$((SECONDS + 300)); it=0
while [ $SECONDS -lt $end ]; do
  it=$((it + 1))
  G9_PCHUNK=1024 "$BIN" "$M" -f "$P/code_prompt.txt" -n 512 --ctx 4096 --temp 0 \
    --mtp 0 --dflash "$D" > "$LOG/sus.txt" 2> "$LOG/sus.log"
  r=$(grep -oE 'decode [0-9]+ tokens [0-9.]+ s \([0-9.]+ tok/s\)' "$LOG/sus.log" | tail -1 | grep -oE '\([0-9.]+ tok/s\)' | tr -d '()tok/s ')
  a=$(grep -oE 'dflash: [0-9]+ cycles, [0-9.]+ drafts and [0-9.]+ accepted' "$LOG/sus.log" | head -1)
  echo "$it,${r:-NA}" >> "$LOG/sustain.csv"
  echo "$it ${a:-NA}" >> "$LOG/sustain-acc.txt"
  echo "   it $it: ${r:-NA} tok/s"
done
cp "$LOG/sus.log" "$LOG/sustain-last.log"

kill $TEL 2>/dev/null; wait $TEL 2>/dev/null
echo "== suite3 done $(date -Is)"