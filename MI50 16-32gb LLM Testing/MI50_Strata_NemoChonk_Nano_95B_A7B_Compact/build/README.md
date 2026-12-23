# Build recipe — Strata `ncx` on gfx906 (MI50)

How the `strata-nemochonk` binary in [`../bin/`](../bin/) was built, and the code changes it contains.

## Code changes

The optimization is a **5-file patch against Strata `715c2c3`** (Strata 0.2.40):

- [`gfx906-ncx-optimizations.patch`](gfx906-ncx-optimizations.patch) — apply with `git apply` on a clean
  `715c2c3` tree, **or** check out the branch `gfx906-ncx-optimizations` (`ef32384`) on
  `tyrvidarBUB/Strata`, which already contains it.

| file | change |
|---|---|
| `engine/include/strata/hip_compat/intrinsics.hpp` | logical-wave32-on-wave64 shim (the enabler; pre-existing working-tree edit, +24/−2) |
| `engine/src/nemochonk/ncx/ncx_hip_gemm.cuh` | gfx906 → RDNA2 fdot2 trunk GEMM (`NCX_WMMA_GEMM=1`) |
| `engine/src/nemochonk/ncx/ncx_expert_grouped_hip.inc` | gfx906 → RDNA2 fdot2 grouped-expert kernels |
| `engine/src/nemochonk/ncx/ncx_expert_grouped.inc` | route `hip_gen==9` to the r2 grouped path |
| `engine/src/nemochonk/ncx/ncx_kernels.cu` | wire the documented-but-unwired `NCX_GROUPED=1` override |

All opt-in via env; the default path is unchanged. (The Option-3 strided GDP scan, `NCX_GDP_SCAN=1`, is an
**existing upstream switch** — no patch needed for it.)

## Toolchain

- ROCm **10.0**, TheRock gfx906 build — here at `~/ai/rocm-gfx906/root/opt/rocm/core-10.0`
  (`ROCM_PATH` / `HIP_PATH` / `CMAKE_PREFIX_PATH` all point here).
- HIP compiler: the TheRock `lib/llvm/bin/clang++`; `GPU_TARGETS=gfx906`; `CMAKE_BUILD_TYPE=Release`.
- No `HSA_OVERRIDE_GFX_VERSION` anywhere. gfx906 is targeted natively.

## Configure + build

From the Strata checkout root (the standalone HIP project lives at `engine/src/nemochonk/hip`):

```sh
export ROCM=~/ai/rocm-gfx906/root/opt/rocm/core-10.0
export ROCM_PATH=$ROCM HIP_PATH=$ROCM CMAKE_PREFIX_PATH=$ROCM
export PATH=$ROCM/bin:$PATH

# configure (produces build-gfx906/CMakeCache.txt: GPU_TARGETS=gfx906, Release)
cmake -S engine/src/nemochonk/hip -B build-gfx906 -DNC_HIP_ARCH=gfx906 -DGPU_TARGETS=gfx906 -DCMAKE_BUILD_TYPE=Release

# build nemochonk_core first (smaller), then ncx
ninja -C build-gfx906 nemochonk_core
ninja -C build-gfx906 ncx          # -> build-gfx906/strata-nemochonk
```

## Run

```sh
export ROCR_VISIBLE_DEVICES=0
export LD_LIBRARY_PATH=$ROCM/lib:$ROCM/lib64
M=.../NemoChonk-Nano-95B-A7B-Compact.strata

# fully optimized (step 1 + step 2 + Option 3):
NCX_WMMA_GEMM=1 NCX_GROUPED=1 NCX_GDP_SCAN=1 \
  build-gfx906/strata-nemochonk run --model "$M" --ids <ids> --gen 1024 --vram-gib 30 --ctx 32768
```

Env switches (all opt-in; drop any to measure that stage):

| env | effect |
|---|---|
| `NCX_WMMA_GEMM=1` | step 1 — fdot2 trunk GEMM (prefill M>8) |
| `NCX_GROUPED=1` | step 2 — grouped-expert prefill (needs T≥32) |
| `NCX_GDP_SCAN=1` | Option 3 — strided GDP scan (existing upstream switch) |
| `NCX_R2_SDOT4=1` | sdot4 grouped variant — **rejected on gfx906** (slower + lossy) |
| `NCX_PROF=1` | per-phase GPU timing on the `bench` command |

## Verification

- `nc_unit_test` → ALL PASS (62 checks). Note: it links `nemochonk_core`, which these edits don't touch,
  so it's an environment sanity check — the optimization is validated by ABBA + parity (see the main
  README), logs in [`build/unit_test.log`](unit_test.log) and [`build/build-*.log`](.).
- Greedy parity + ABBA results: see the main README and [`../bench/`](../bench/).