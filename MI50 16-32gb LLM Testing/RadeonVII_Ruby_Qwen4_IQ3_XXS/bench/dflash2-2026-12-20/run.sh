#!/bin/bash
# Exact commands behind REPORT-2026-12-20-dflash2.md (Radeon VII, HIP 2).
# Engine: ~/ai/FITQ/engines/ruby-fitq/build-v213/bin/g9-gen (ruby-gfx906 v2.1.3 copy)
# Model:  ~/ai/FITQ/models/qwen4-iq3xxs/Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf
# Drafter: ~/ai/FITQ/downloads/dflash2-foobarbif-q80.gguf (sha256 1e439e77...704a)
export ROCM_PATH=~/ai/rocm-gfx906/root/opt/rocm/core-10.0
export LD_LIBRARY_PATH=$ROCM_PATH/lib:$ROCM_PATH/lib/llvm/lib
export ROCBLAS_TENSILE_LIBPATH=$ROCM_PATH/lib/rocblas/library
export HIP_VISIBLE_DEVICES=2
unset HSA_OVERRIDE_GFX_VERSION ROCR_VISIBLE_DEVICES G9_RSPLIT
B=g9-gen; M=$MODEL; D=$DRAFT
run() { local tag=$1 p=$2 n=$3; shift 3
  G9_PCHUNK=1024 $B $M -f $p -n $n --ctx 4096 --temp 0 "$@" \
    > f-$tag.txt 2> f-$tag.log; }

# n=1024 finals (report table; f-* artifacts)
run code-plain code_prompt.txt 1024 --mtp 0
run code-mtp1  code_prompt.txt 1024 --mtp 1
run code-dfl   code_prompt.txt 1024 --mtp 0 --dflash $D
run chat-plain chat_prompt.txt 1024 --mtp 0
run chat-mtp1  chat_prompt.txt 1024 --mtp 1
run chat-dfl   chat_prompt.txt 1024 --mtp 0 --dflash $D
# parity: every spec mode must cmp-equal the plain greedy baseline
# correctness gates (g-* artifacts used n=256):
#   --mtp 0|1|2|4, --dflash, --dflash --mtp 2   (all --temp 0)
# gates: --check-n, --check-pf ; width sweep: G9_DFLASH_W=1 2 3 5 7 (w*.log)
