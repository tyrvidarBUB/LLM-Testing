# Inkling 2 Mini on two AMD Instinct MI25s

How to run Inkling 2 Mini SQv2-20 on two MI25s. The steps below were run on one machine and are written so another PC with the same class of hardware can follow them.

Paths use `~/ai`. `~` is the home directory of the account that will run the server. This tree is separate from a Qwen gfx900 Strata checkout. Do not configure, patch, or rebuild that Qwen engine while following this guide. The Qwen binary reads GGUF. This pack starts with the bytes `STRATA`, and that binary exits with `not a GGUF file (bad magic)`.

Port **<port>** leaves **<port>**, **<port>**, and **<port>** free. SQv2-20 uses both MI25s. Anything else that needs those cards has to be stopped first.

## Requirements

SQv2-20 is about 18 GiB. It does not fit on one 16 GB card. The running server splits the experts across the two GPUs and reported **0 experts in RAM**. This is not the Qwen IQ3_S layout, where the expert set and a 26.8 GiB n-gram table sit in system memory. You still need enough RAM to map the weight file and run the OS. The reference machine has **125 GB**. A 64 GB floor is a Qwen IQ3_S requirement, not a number measured for this pack.

| Item | This setup |
| --- | --- |
| GPUs | Two AMD Instinct MI25, 16 GB HBM2 each (Vega 10, gfx900). HIP numbers them GPU 0 and GPU 1. After a WX 9100 VBIOS flash they show up as `AMD Radeon Pro WX 9100`. |
| Display | A separate display card. On the reference machine that is a Quadro P2000. It is not a HIP device. |
| CPU | AVX2 is enough. The reference CPU is a Xeon E5-2690 v3 (12 cores). The host compile used GCC 13. |
| Disk | About 18 GB for SQv2-20, plus the shallow source tree. Add about 13 GB if you also keep SQ-15. Add about 13 GB if you do not already have the gfx900 ROCm virtualenv from the Qwen build. |
| OS | Linux with the `amdgpu` driver, `/dev/kfd`, and `/dev/dri`. Python 3.12, git, curl, cmake, and a C++20 compiler. These steps do not use Docker. `ninja` is not required. |
| Port | <port>, bound to `127.0.0.1` only. There is no API key. |

Upstream Strata HIP packages are wave32 (RDNA2 and newer). They do not include gfx900. gfx906 images do not run on these cards. The Inkling engine's own HIP plugin will compile gfx900 once the patch below is applied. Strata's main `hip_backend.cmake` still rejects gfx900. This build does not go through that file.

## What gets installed

| Piece | Location |
| --- | --- |
| Source | `~/ai/strata-inkling`, shallow clone of [Niko1221/Strata](https://github.com/Niko1221/Strata) tag `v0.2.23`, commit `4560d03793482ef367294cfbd86a4df8d5679e72` |
| Patch | `gfx900-fdot2.patch` in this repo, applied to `engine/src/inkling2/hip/ink_hip_common.hip.h` |
| ROCm | TheRock wheels `rocm[libraries,devel]==7.14.0a20260612` from `https://rocm.nightlies.amd.com/v2/gfx900/`, in `~/ai/strata/.venv` |
| Engine | `~/ai/strata-inkling/build-gfx900/strata-inkling`, strata-inkling **0.1.70**, Unix Makefiles, Release |
| Weights | `~/ai/Strata-data/models/inkling-2-mini/Inkling-2-Mini-SQv2-20.strata` |
| Serve tokenizer | `~/ai/Strata-data/models/inkling-2-mini/serve-tokenizer` |
| Web UI | `~/ai/strata/.venv/bin/python` running `terminal/serve/server.py` from the Inkling checkout |
| Launcher | `run-inkling-sqv2-20.sh` from this repo |
| Log | `~/ai/strata-inkling/inkling-sqv2-20.log` |

The only source change is the patch. gfx900 stays `AmdGen::Unknown`. That selects the same non-WMMA path as RDNA2. `sdot4` already had a scalar fallback. WMMA kernels are not compiled for this architecture.

## 1. Let your user open the GPUs

Both MI25s must show up as KFD GPU nodes, and your user must be able to open `/dev/kfd` and the render nodes under `/dev/dri`.

```bash
python3 -c 'open("/dev/kfd","rb").close(); print("kfd ok")'
```

If that fails, add a seat ACL and the render group. A udev rule that does this:

```
SUBSYSTEM=="kfd", KERNEL=="kfd", TAG+="uaccess", GROUP="render", MODE="0660"
```

Save that as `/etc/udev/rules.d/70-kfd-uaccess.rules`, then:

```bash
sudo udevadm control --reload-rules
sudo udevadm trigger
sudo usermod -aG render,video "$USER"
```

Group membership applies to a new login. Confirm both cards before building:

```bash
python3 - << 'PY'
import os
base = "/sys/class/kfd/kfd/topology/nodes"
n = 0
for name in sorted(os.listdir(base), key=int):
    props = {}
    for line in open(os.path.join(base, name, "properties")):
        k, _, v = line.partition(" ")
        props[k] = v.strip()
    if int(props.get("simd_count") or 0) == 0:
        continue
    print(f"HIP {n}: node {name} name={open(os.path.join(base, name, 'name')).read().strip()}")
    n += 1
PY
```

HIP 0 and HIP 1 must both be the Vega 10 cards. A NVIDIA display card does not appear in this list. If an AMD display card does, set `HIP_VISIBLE_DEVICES` so the two MI25s are `0` and `1` before you launch. The launchers in this repo set that variable.

## 2. gfx900 ROCm compiler

The device compiler is TheRock clang from the gfx900 nightly, not a distro `hipcc` and not a gfx906 package.

If you already followed the [Qwen MI25 setup](https://github.com/tyrvidarBUB/MI25_Qwen3.8_Flash_Build) and `~/ai/strata/.venv` contains those wheels, reuse it. Do not re-run setup inside `~/ai/strata`, and do not replace `~/ai/strata/engine/strata`.

If that virtualenv does not exist yet:

```bash
mkdir -p ~/ai/strata
python3 -m venv ~/ai/strata/.venv
~/ai/strata/.venv/bin/pip install --disable-pip-version-check \
  --index-url https://rocm.nightlies.amd.com/v2/gfx900/ \
  'rocm[libraries,devel]==7.14.0a20260612'
~/ai/strata/.venv/bin/pip install --disable-pip-version-check -r ~/ai/strata-inkling/terminal/requirements.txt
```

Install the Python requirements after the clone in the next step. The web UI imports `jinja2`. The system Python on the reference machine did not have it. The Qwen virtualenv did, and that is the interpreter the launcher uses.

When the wheels are in place:

```bash
~/ai/strata/.venv/bin/rocminfo | awk '/Agent |Marketing Name:|Device Type: GPU/'
```

Expect two `AMD Radeon Pro WX 9100` GPU agents if the cards were flashed that way. Unflashed MI25s can show a different marketing name and still be gfx900.

The clang you will pass to CMake is:

```text
~/ai/strata/.venv/lib/python3.12/site-packages/_rocm_sdk_devel/lib/llvm/bin/clang++
```

The HIP runtime next to it is `libamdhip64.so` in that same `lib` directory. A different Python version changes the `python3.12` path segment. Point the build at the directories that exist in your virtualenv.

## 3. Clone tag v0.2.23

SQv2-20 needs strata-inkling 0.1.70. That engine is the `v0.2.23` tag. Older 0.2.22 builds refuse the v2 pack.

```bash
git clone --depth 1 --branch v0.2.23 https://github.com/Niko1221/Strata.git ~/ai/strata-inkling
cd ~/ai/strata-inkling
git rev-parse HEAD
```

The reference checkout is `4560d03793482ef367294cfbd86a4df8d5679e72`.

If the ROCm virtualenv was created before the clone, install the server packages now:

```bash
~/ai/strata/.venv/bin/pip install --disable-pip-version-check \
  -r ~/ai/strata-inkling/terminal/requirements.txt
```

## 4. Apply the gfx900 patch

Vega 10 has no packed `v_dot2_f32_f16`. A stock compile of `fdot2_f32` fails with `needs target feature dot10-insts`. The same builtin compiles for gfx906, and a gfx906 binary still does not run on these cards.

`gfx900-fdot2.patch` replaces that builtin, for gfx900 / 902 / 904 / 90c only, with the two half-precision products in software. Every other architecture keeps `__builtin_amdgcn_fdot2`.

From the clone, with this repo checked out beside it or with the patch path edited:

```bash
cd ~/ai/strata-inkling
git apply /path/to/gfx900-fdot2.patch
```

That is the only edit. Do not copy this tree over `~/ai/strata`.

## 5. Build strata-inkling

Configure the Inkling engine on its own. Do not run Strata `setup.py --backend hip` for this model. That path uses `engine/cmake/hip_backend.cmake`, which stops on gfx900.

```bash
cd ~/ai/strata-inkling
HP="$HOME/ai/strata/.venv/lib/python3.12/site-packages/_rocm_sdk_devel"
CORE="$HOME/ai/strata/.venv/lib/python3.12/site-packages/_rocm_sdk_core"
cmake -G "Unix Makefiles" -S engine/src/inkling2 -B build-gfx900 \
  -DCMAKE_BUILD_TYPE=Release \
  -DSTRATA_ENABLE_HIP=ON \
  -DSTRATA_ENABLE_CUDA=OFF \
  -DSTRATA_BUILD_TESTS=OFF \
  -DSTRATA_HIP_ARCHS=gfx900 \
  -DSTRATA_HIP_CXX="$HP/lib/llvm/bin/clang++" \
  -DSTRATA_ROCM_PATH="$HP" \
  -DSTRATA_HIP_RUNTIME_LIB="$HP/lib/libamdhip64.so" \
  -DCMAKE_EXE_LINKER_FLAGS="-Wl,-rpath,$HP/lib -Wl,-rpath,$CORE/lib"
cmake --build build-gfx900 --target strata-inkling -j6
```

`-j6` is what the reference 12-core machine used. The device compile of `ink_hip_backend.hip.cpp` is one long translation unit. Host files build in parallel around it.

`STRATA_BUILD_TESTS=OFF` still generates a few extra test binaries in that directory. `--target strata-inkling` is the server binary.

The runpath is the two ROCm `lib` directories above, so the virtualenv has to stay where it was at link time. Check the version string:

```bash
strings ~/ai/strata-inkling/build-gfx900/strata-inkling | grep -F 0.1.70
```

## 6. Download SQv2-20

Weights, tokenizer, and chat template come from `strata-engine/Inkling-2-Mini-Strata` at commit `5623ceb47d7a01db827460ce1c23e7818a75661b`. The pack is Apache-2.0. It is not gated.

| File | Bytes | SHA-256 |
| --- | --- | --- |
| `Inkling-2-Mini-SQv2-20.strata` | 19374768128 | `429671f8eb5b50e593856e6eb82ebb7da9d1f07e99b553438b196f72cc86a6d6` |
| `tokenizer.json` | 26178678 | keep this file; the serve tokenizer is a different directory |
| `chat_template.jinja` | 6868 | |
| `config.json` | small sidecar | |
| `tokenizer_config.json` | small sidecar | |
| `special_tokens_map.json` | small sidecar | |

The SQv2-20 hash is the pin in `terminal/strata_control/inkling_family.py` on this tag. The file on the reference machine matches it. `SHA256SUMS.txt` on the model repo lists the older SQ-10, SQ-15, and SQ-20 names. Check SQv2-20 with `sha256sum` yourself.

```bash
DEST=~/ai/Strata-data/models/inkling-2-mini
BASE=https://huggingface.co/strata-engine/Inkling-2-Mini-Strata/resolve/5623ceb47d7a01db827460ce1c23e7818a75661b
mkdir -p "$DEST"
curl -L --fail -C - -o "$DEST/Inkling-2-Mini-SQv2-20.strata" \
  "$BASE/Inkling-2-Mini-SQv2-20.strata"
curl -L --fail -C - -o "$DEST/tokenizer.json" "$BASE/tokenizer.json"
curl -L --fail -C - -o "$DEST/chat_template.jinja" "$BASE/chat_template.jinja"
curl -L --fail -C - -o "$DEST/config.json" "$BASE/config.json"
curl -L --fail -C - -o "$DEST/tokenizer_config.json" "$BASE/tokenizer_config.json"
curl -L --fail -C - -o "$DEST/special_tokens_map.json" "$BASE/special_tokens_map.json"
```

`-C -` resumes a partial file. Do not start the server until `Inkling-2-Mini-SQv2-20.strata` is exactly 19374768128 bytes.

The model config in that directory reports 24 layers, hidden size 2304, vocab 201024, and `model_max_length` 1048576. The server in this guide does not allocate that full window.

## 7. Build the serve tokenizer

The web server does not read Hugging Face `tokenizer.json` directly. Convert it once. The tool writes `vocab.json`, `merges.txt`, and a small `tokenizer.json` into the output directory. Do not point `--out` at the weight directory. That would replace the 26178678-byte Hugging Face file.

```bash
cd ~/ai/strata-inkling
~/ai/strata/.venv/bin/python terminal/tools/inkling_tokenizer.py \
  --hf-json ~/ai/Strata-data/models/inkling-2-mini/tokenizer.json \
  --template ~/ai/Strata-data/models/inkling-2-mini/chat_template.jinja \
  --out ~/ai/Strata-data/models/inkling-2-mini/serve-tokenizer
```

## 8. Start, stop, and check

Copy `run-inkling-sqv2-20.sh` from this repo somewhere on your `PATH`, or run it from the clone of this repo. It rewrites `~/ai/strata-inkling/inkling-sqv2-20.json` on each start, then runs the web server.

```bash
chmod +x run-inkling-sqv2-20.sh
./run-inkling-sqv2-20.sh
```

Leave that terminal open. Ctrl-C stops the server and frees both cards.

The engine flags are:

```text
--serve --native <SQv2-20 pack> --gpus 0,1 --max-context 65536 --kv fp16 --draft off --parallel 1
```

`HIP_VISIBLE_DEVICES=0,1`. This is expert parallel, not the Qwen `--layer-split 27`. A layer split on the Qwen engine also asks for `--expert-profile`, and it still cannot read this file.

Chat on this PC: `http://127.0.0.1:<port>`

The listener is localhost only. Opening it on the LAN would expose a server with no API key. This guide does not do that.

On a good load the engine log contains a line like:

```text
Dual-GPU EP2 active: GPU0 (AMD Radeon Pro WX 9100, 1509 exp, 7.21 GiB) + GPU1 (AMD Radeon Pro WX 9100, 1563 exp, 7.41 GiB), RAM=0 | split=0.50 p2p=pinned
```

`p2p=pinned` means the two cards have no working peer copy. Transfers go through pinned host memory. There is no XGMI link on this pair.

At `--max-context 65536` the loader's expert-arena budget on the reference boot was about 10.7 GiB after it reserved the fp16 cache. The same pack at 2048 tokens used about 7.21 GiB and 7.41 GiB of experts and still had cache headroom. 65536 is the setting in the launcher. The trained 1048576 window was not allocated.

A greedy smoke at context 2048, effort 0, prompt `17*23`, decoded to `391` and then the end-of-message markers. That was 28 prompt tokens and 3 output tokens. It checks that the scalar dot and the wave64 grouping return a real answer. It is not a tokens-per-second benchmark. This write-up does not claim a steady decode rate.

Both cards go idle after Ctrl-C. The Qwen servers on <port> and <port> can be started again after that.

## 9. Optional: SQ-15 on one card

The same binary loads `Inkling-2-Mini-SQ-15.strata` on GPU 0 and leaves GPU 1 free. The file is 14348316672 bytes, SHA-256 `2ea32eed533afba257e2cbee7b073dc2c3da80fe55d1d2d794779b5498e30737`.

```bash
curl -L --fail -C - -o "$DEST/Inkling-2-Mini-SQ-15.strata" \
  "$BASE/Inkling-2-Mini-SQ-15.strata"
```

`run-inkling-sq15.sh` serves it at `http://127.0.0.1:<port>` with `--gpu 0 --max-context 32768 --kv fp16 --draft off`. On the reference machine the engine also got past expert placement at 8192 fp16 and at 73728 fp8. The launcher stays at 32768 fp16. After the weights were resident the loader reported about 2304 MiB free and capped the prefill chunk at 512. SQ-15 and SQv2-20 both want GPU 0, so do not run them together.

SQ-10 is a smaller pack in the same Hugging Face repo. It was not run for this guide.

## Limits

- **One pair of cards for SQv2-20.** Expert parallel fills both MI25s. A llama.cpp server, the Qwen Strata server, and this server cannot share them.
- **Do not point the Qwen 0.1.59.1 binary at this pack.** The header is `STRATA`, not GGUF. `--layer-split 27` does not apply.
- **Do not rebuild `~/ai/strata/engine` for this model.** A later Qwen setup that passes `-DSTRATA_ENABLE_HIP=ON` is the wave32 path and is the wrong switch for the Qwen gfx900 engine too.
- **Drafting is off.** `ink_hip_backend` loads DFlash 2 only when the device warp size is 32. Vega 10 is wave64, so the drafter does not start. The launcher passes `--draft off` and does not download the drafter sidecar.
- **Pictures are off.** The Vision shard was not part of this server. The engine was started without `--vision`.
- **No peer DMA.** `p2p=pinned` is the path these two cards actually took.
- **Context.** 65536 fp16 is the served window for SQv2-20. The pack's `model_max_length` is 1048576. That allocation was not tested and is not what the launcher requests.
- **localhost.** Port <port> has no API key. Keep the bind on `127.0.0.1` unless you add your own gate in front of it.
