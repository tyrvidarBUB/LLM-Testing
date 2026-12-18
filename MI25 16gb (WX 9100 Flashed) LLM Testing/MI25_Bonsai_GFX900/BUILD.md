# gfx900 HIP build

PrismML's llama.cpp fork, HIP only, compiled for gfx900 and nothing else. The steps were run on one Linux box that already had the gfx900 TheRock stack from the [Strata MI25 setup](https://github.com/tyrvidarBUB/MI25_Qwen3.8_Flash_Build). Another PC with the same class of card can follow them. Paths use `~/ai`. `~` is the home directory of the account that builds and runs the server.

The finished binary is for the CPU it was compiled on (`-march=native`). Build it on the machine that will run it.

## Requirements

| Item | This build |
| --- | --- |
| GPU | One AMD Vega 10 (gfx900). The reference cards are Instinct MI25s, 16 GB HBM2, flashed to Radeon Pro WX 9100, 170 W cap, 256 MB CPU-visible BAR. Wave64. No matrix cores, no XGMI, no packed integer dot, no `v_dot2_f32_f16`. |
| Display | A separate display card. The reference machine uses a Quadro P2000. It is not a HIP device. |
| Other GPUs | An Instinct MI50 (gfx906) may be in the same machine. Hide it. This binary is gfx900 only. |
| CPU | AVX2. The reference CPU is a Xeon E5-2697 v4 (18 cores / 36 threads). |
| RAM | The compile is comfortable in 32 GB. The reference machine has about 125 GB. |
| Disk | A few GB for the source tree and the `build-gfx900` directory, plus the 7.2 GB GGUF. |
| OS | Linux, `amdgpu`, `/dev/kfd`, `/dev/dri`. The user who runs the server must be able to open those devices. |
| Tools | git, CMake 3.21 or newer, Ninja, a C++ toolchain. This build used CMake 3.28.3 and Ninja 1.12.1. OpenSSL headers are optional. Without them the server speaks HTTP only. |
| ROCm | TheRock gfx900 wheels already installed for the Strata build. HIP reported here was **7.14.60850-1b2a555677**, AMD clang 23. Leave any gfx906 ROCm tree off this process. |

Confirmed on the compiler before the build: `hipcc --offload-arch=gfx900` reaches the device code, `oclc_abi_version_400.bc` is in the devel bitcode directory, and `librocblas.so.5` from the gfx900 library package contains gfx900 kernels. The gfx900 Tensile files live under `lib/rocblas/library/gfx900` (182 files, about 26 MB, on the stack used here). hipBLASLt is installed and is not used. llama.cpp's HIP GEMM goes through hipBLAS and rocBLAS.

## Do not set these

- `HSA_OVERRIDE_GFX_VERSION`. A gfx906 override will not make this binary legal on Vega 10, and a gfx900 override will not make it legal on the MI50.
- `GPU_TARGETS` to a list that includes gfx906, gfx1030, or a generic gfx9 target. One arch: `gfx900`.
- `GGML_VK_VISIBLE_DEVICES`. That renumbers Vulkan devices for every other llama.cpp server in the same environment.
- A gfx906 ROCm prefix (`/opt/rocm` from an MI50 install, or a separate gfx906 tree) as `ROCM_PATH`, `HIP_PATH`, or the front of `LD_LIBRARY_PATH`.

`HIP_VISIBLE_DEVICES` must name one gfx900 GPU. On a box whose only accelerators are two MI25s, those are usually `0` and `1`. On the reference machine an MI50 enumerates first, so the MI25s are `1` and `2`. Check before the first load:

```bash
ROCBLAS_TENSILE_LIBPATH="$LIBS/lib/rocblas/library" \
ROCM_PATH="$DEVEL" HIP_PATH="$DEVEL" \
LD_LIBRARY_PATH="$LIBS/lib:$DEVEL/lib:$CORE/lib" \
rocminfo | awk '/Agent |Name:|Uuid:|Device Type:/{print}'
```

Use the agent that prints `gfx900`. Pass that index as `HIP_VISIBLE_DEVICES`. Inside that mask the device is `ROCm0`.

## 1. ROCm roots

Reuse the Strata virtualenv. Do not reinstall it over the Qwen engine.

```bash
PY=~/ai/strata/.venv/lib/python3.12/site-packages
DEVEL="$PY/_rocm_sdk_devel"
CORE="$PY/_rocm_sdk_core"
LIBS="$PY/_rocm_sdk_libraries_gfx900"
```

The Python version is part of the path. A 3.11 venv would use `python3.11` there instead.

`$DEVEL/lib/llvm/bin/clang++` is the HIP compiler. `$DEVEL/lib/llvm/amdgcn/bitcode` is the device-library directory. `$LIBS/lib` holds `librocblas.so.5` and `libhipblas.so.3` for this family. `$DEVEL/lib` holds `libamdhip64.so.7`.

## 2. Clone

This commit is the one that was compiled and timed. Later `prism` commits are not what the table in `bench/` measures.

```bash
git clone --branch prism --depth 1 https://github.com/PrismML-Eng/llama.cpp.git ~/ai/llama.cpp-prism
cd ~/ai/llama.cpp-prism
git fetch --depth 1 origin ba8becbe83fc7026ead9775f9f9696b576f64417
git checkout ba8becbe83fc7026ead9775f9f9696b576f64417
```

Reported version after the link: `0.7.0-dev (build 1, commit ba8becb)`.

Keep this tree separate from any stock llama.cpp install. The Vulkan servers on the reference machine stay on their own binaries.

## 3. Configure and build

```bash
export ROCM_PATH="$DEVEL" HIP_PATH="$DEVEL"
export HIP_PLATFORM=amd HIP_COMPILER=clang HIP_RUNTIME=rocclr
export HIP_DEVICE_LIB_PATH="$DEVEL/lib/llvm/amdgcn/bitcode"
export PATH="$CORE/bin:$DEVEL/bin:$DEVEL/lib/llvm/bin:$PATH"

cmake -S . -B build-gfx900 -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DGGML_HIP=ON \
  -DGPU_TARGETS=gfx900 \
  -DGGML_VULKAN=OFF \
  -DGGML_CUDA=OFF \
  -DGGML_NATIVE=ON \
  -DCMAKE_HIP_COMPILER="$DEVEL/lib/llvm/bin/clang++" \
  -DCMAKE_HIP_COMPILER_ROCM_ROOT="$DEVEL" \
  -DCMAKE_PREFIX_PATH="$DEVEL;$LIBS;$CORE" \
  -DCMAKE_HIP_FLAGS="--rocm-path=$DEVEL --rocm-device-lib-path=$DEVEL/lib/llvm/amdgcn/bitcode"

cmake --build build-gfx900 --target llama-server llama-cli llama-bench -j 10
```

Check the generated compile lines before a long rebuild if you change flags. Every HIP file must say `--offload-arch=gfx900` and must not mention another arch.

On the reference CPU, `-j 10` finished those three targets in about 6 minutes (393 steps). The products are `build-gfx900/bin/llama-server`, `llama-cli`, and `llama-bench`.

`find_package` needs hip, hipblas, and rocblas. It does not need hipBLASLt. `GGML_HIP_NO_VMM` stays at its default (on). These cards do not have HIP virtual memory management.

## 4. Runtime

```bash
export HIP_VISIBLE_DEVICES=1          # one gfx900 index from rocminfo
unset HSA_OVERRIDE_GFX_VERSION
unset GGML_VK_VISIBLE_DEVICES
export ROCM_PATH="$DEVEL" HIP_PATH="$DEVEL"
export ROCBLAS_TENSILE_LIBPATH="$LIBS/lib/rocblas/library"
export LD_LIBRARY_PATH="$HOME/ai/llama.cpp-prism/build-gfx900/bin:$LIBS/lib:$DEVEL/lib:$CORE/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
```

`LD_LIBRARY_PATH` puts the gfx900 rocBLAS ahead of any other `librocblas.so.5`. `ROCBLAS_TENSILE_LIBPATH` points at the directory that contains the `gfx900` kernel folder.

`llama-cli --list-devices` should print one line: `ROCm0`, a WX 9100, gfx900, about 16368 MiB.

## 5. Weights and server

The file that was timed is the stock Q2_0 from [prism-ml/Ternary-Bonsai-2.5-27B-GGUF](https://huggingface.co/prism-ml/Ternary-Bonsai-2.5-27B-GGUF):

| File | Bytes |
| --- | ---: |
| `Ternary-Bonsai-2.5-27B-Q2_0.gguf` | 7673194848 |

Architecture `qwen35`, 26.90 B parameters, text only, Apache-2.0. Pass `--no-mmproj`. A projector shipped for a different Qwen model in the same directory will otherwise be picked up.

f16 KV for this layout is 64 KiB per token. A 65536 context is 4 GiB, which fits beside the 7.14 GiB file on a 16 GB card. Do not raise the context to 131072 with f16 KV on 16 GB.

`run-bonsai-mi25-hip.sh` listens on port **<port>**. Set `HIP_VISIBLE_DEVICES` to one gfx900 card before starting it. The window stays open. Ctrl-C stops the server and releases the card. Sampling is the model card's thinking preset: temp 1.0, top_k 20, top_p 0.95, min_p 0, reasoning effort medium. The template default is `xhigh`, and `low` behaves like `xhigh` on this model.

PTQ1_0 and PQ2_0 were not downloaded and were not timed. Those packings need this fork. The integer-dot speed published for them is an RDNA2 and newer result. Vega 10 does not have that instruction. The HIP code on gfx900 multiplies the four bytes and adds them up.

## 6. What the binary is doing on gfx900

- `__gfx900__` dot-product of four signed bytes is four `v_mul_i32_i24` plus `v_add3_u32`. It does not call `__builtin_amdgcn_sdot4` (that path is gfx906, CDNA, and RDNA2).
- The unsigned-by-signed dot used by the ternary kernels is a scalar byte multiply on every HIP target.
- HIP builds keep the plain array-of-structures Q8_1 layout. The NVIDIA planar PTQ1 layout is compiled out.
- `v_dot2_f32_f16` is not enabled for gfx900. Half values are expanded and multiplied as floats.
- Matrix-core kernels are not selected. rocBLAS Tensile covers the GEMMs that hipBLAS sends it, which is where the prompt rate comes from.

An 8 GB Vega 56 or Vega 64 is the same ISA, so this binary can load there. The short bench occupied 7.22 GiB, which leaves a small context and no room for a desktop on that card. That configuration was not run.
