#!/bin/bash
# Suite 2 — DFlash2 breadth on VII + Qwen4 IQ3_XXS: workload variety, long
# decode with telemetry, long context, repeat variance. Greedy (--temp 0).
set -uo pipefail
HERE=~/ai/FITQ
LOG=$HERE/logs/s2
mkdir -p "$LOG"
BIN=$HERE/engines/ruby-fitq/build-v213/bin/g9-gen
M=$HERE/models/qwen4-iq3xxs/Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf
D=$HERE/downloads/dflash2-foobarbif-q80.gguf
unset HSA_OVERRIDE_GFX_VERSION ROCR_VISIBLE_DEVICES G9_RSPLIT
export ROCM_PATH=~/ai/rocm-gfx906/root/opt/rocm/core-10.0
export LD_LIBRARY_PATH=$ROCM_PATH/lib:$ROCM_PATH/lib/llvm/lib
export ROCBLAS_TENSILE_LIBPATH=$ROCM_PATH/lib/rocblas/library
export HIP_VISIBLE_DEVICES=2

TEL=
tel_start() { ( while :; do rocm-smi --showtemp --showpower 2>/dev/null | grep 'GPU\[2\]' >> "$LOG/telemetry.txt"; echo "--- $(date +%T)" >> "$LOG/telemetry.txt"; sleep 5; done ) & TEL=$!; }
tel_stop()  { kill "$TEL" 2>/dev/null; wait "$TEL" 2>/dev/null; }

run() { # tag prompt n ctx extra...
  local tag=$1 p=$2 n=$3 ctx=$4; shift 4
  echo "-- $tag $(date -Is)"
  G9_PCHUNK=1024 "$BIN" "$M" -f "$HERE/scripts/$p" -n "$n" --ctx "$ctx" --temp 0 "$@" \
    > "$LOG/$tag.txt" 2> "$LOG/$tag.log"
  grep -oE 'decode [0-9]+ tokens [0-9.]+ s \([0-9.]+ tok/s\)' "$LOG/$tag.log" | tail -1
}

echo "== workloads n=1024 ctx4096 $(date -Is)"
for p in json edit math; do
  run $p-plain $p\_prompt.txt 1024 4096 --mtp 0
  run $p-mtp1  $p\_prompt.txt 1024 4096 --mtp 1
  run $p-dfl   $p\_prompt.txt 1024 4096 --mtp 0 --dflash $D
  cmp -s "$LOG/$p-plain.txt" "$LOG/$p-mtp1.txt"  && echo "$p mtp1 parity: $([ $? = 0 ] && echo OK)"
  cmp -s "$LOG/$p-plain.txt" "$LOG/$p-dfl.txt"   && echo "$p dflash parity: $([ $? = 0 ] && echo OK)"
done

echo "== long decode n=4096 with telemetry $(date -Is)"
tel_start
run long-plain code_prompt.txt 4096 8192 --mtp 0
run long-mtp1  code_prompt.txt 4096 8192 --mtp 1
run long-dfl   code_prompt.txt 4096 8192 --mtp 0 --dflash $D
tel_stop
for t in long-plain long-mtp1 long-dfl; do cmp -s "$LOG/long-plain.txt" "$LOG/$t.txt" && echo "$t parity OK" || echo "$t PARITY DIFF"; done

echo "== long context ctx32768 $(date -Is)"
run ctx32k-plain code_prompt.txt 1024 32768 --mtp 0
run ctx32k-dfl   code_prompt.txt 1024 32768 --mtp 0 --dflash $D
cmp -s "$LOG/ctx32k-plain.txt" "$LOG/ctx32k-dfl.txt" && echo "ctx32k parity OK" || echo "ctx32k PARITY DIFF"

echo "== variance: 2 more reps of the headline triple $(date -Is)"
for r in b c; do
  run code-plain-$r code_prompt.txt 1024 4096 --mtp 0
  run code-mtp1-$r  code_prompt.txt 1024 4096 --mtp 1
  run code-dfl-$r   code_prompt.txt 1024 4096 --mtp 0 --dflash $D
done
echo "suite2 done $(date -Is)"
