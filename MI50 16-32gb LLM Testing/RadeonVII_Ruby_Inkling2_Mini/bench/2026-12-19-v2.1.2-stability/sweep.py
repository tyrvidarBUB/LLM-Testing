#!/usr/bin/env python3
"""ctx sweep: in-VRAM prefill/decode vs allocated ctx — Inkling 2 Mini IQ3_S, Radeon VII.

Replicates the Qwen4 anomaly methodology (RadeonVII-in-VRAM-QSA-prefill-anomaly.md):
one fresh server per --ctx, a fixed ~2.6k-token probe prompt with a unique leading
number (prefix cache cannot inflate), rates from the engine's /metrics deltas,
decode 128 tokens. The fit line and VRAM usage are captured per ctx.

Usage: python3 sweep.py <outdir> <ctx,ctx,...>
"""
import glob
import json
import os
import signal
import subprocess
import sys
import time
import urllib.request

BIN = "~/ai/ruby-gfx906/build/bin/g9-server"
MODEL = "~/ai/Strata-data/models/inkling-2-mini/Inkling-2-Mini-GSQ-RCO-IQ3_S.gguf"
BASE = "http://127.0.0.1:<port>"
ALIAS = "inkling-2-mini-iq3s"
VII_PCI = "0000:08:00.0"
ROCM = "~/ai/rocm-gfx906/root/opt/rocm/core-10.0"

BASE_PARA = ("The history of the Roman Empire began in the valley of the Tiber "
             "and grew through monarchy, republic, and principate into the "
             "largest state the western world had yet seen, its laws, roads, "
             "and latin outlasting the empire that spread them. ")


def vii_hip():
    i = 0
    for d in sorted(glob.glob("/sys/class/kfd/kfd/topology/nodes/*")):
        props = os.path.join(d, "properties")
        if not os.path.exists(props):
            continue
        dev = simd = None
        with open(props) as fh:
            for ln in fh:
                if ln.startswith("device_id "):
                    dev = ln.split()[1]
                elif ln.startswith("simd_count "):
                    simd = ln.split()[1]
        if simd == "0":
            continue
        if dev in ("26287", "0x66af"):
            return str(i)
        i += 1
    raise SystemExit("no Radeon VII (0x66af) in the KFD topology")


def metrics():
    with urllib.request.urlopen(BASE + "/metrics", timeout=10) as r:
        out = {}
        for line in r.read().decode().splitlines():
            if " " in line and not line.startswith("#"):
                k, v = line.split(" ", 1)
                try:
                    out[k] = float(v)
                except ValueError:
                    pass
        return out


def chat(prompt, max_tokens, timeout=600):
    body = json.dumps({
        "model": ALIAS,
        "messages": [{"role": "user", "content": prompt}],
        "max_tokens": max_tokens,
        "temperature": 0,
    }).encode()
    req = urllib.request.Request(BASE + "/v1/chat/completions", data=body,
                                 headers={"Content-Type": "application/json"})
    t0 = time.time()
    with urllib.request.urlopen(req, timeout=timeout) as r:
        d = json.load(r)
    return d, time.time() - t0


def main():
    outdir, ctx_arg = sys.argv[1], sys.argv[2]
    ctxs = [int(x) for x in ctx_arg.split(",")]
    os.makedirs(outdir, exist_ok=True)

    env = os.environ.copy()
    env["ROCM_PATH"] = ROCM
    env["HIP_PATH"] = ROCM
    env["HIP_VISIBLE_DEVICES"] = vii_hip()
    env["LD_LIBRARY_PATH"] = ROCM + "/lib:" + ROCM + "/lib/llvm/lib"
    env["ROCBLAS_TENSILE_LIBPATH"] = ROCM + "/lib/rocblas/library"
    env.pop("HSA_OVERRIDE_GFX_VERSION", None)

    for ctx in ctxs:
        logp = os.path.join(outdir, f"server-ctx{ctx}.log")
        logf = open(logp, "w")
        p = subprocess.Popen(
            [BIN, MODEL, "--host", "127.0.0.1", "--port", "18197",
             "--alias", ALIAS, "--ctx", str(ctx)],
            stdout=logf, stderr=subprocess.STDOUT, env=env, cwd="~/ai")
        ok = False
        for _ in range(45):
            time.sleep(2)
            if p.poll() is not None:
                break
            try:
                with urllib.request.urlopen(BASE + "/health", timeout=3) as r:
                    if json.load(r).get("status") == "ok":
                        ok = True
                        break
            except Exception:
                pass
        if not ok:
            rec = {"ctx": ctx, "error": "server failed to start", "exit_code": p.poll()}
            print(f"ctx {ctx}: FAILED to start (exit {p.poll()})")
            with open(os.path.join(outdir, "sweep.jsonl"), "a") as fh:
                fh.write(json.dumps(rec) + "\n")
            if p.poll() is None:
                p.kill()
            logf.close()
            continue
        fit = None
        with open(logp, errors="replace") as fh:
            for ln in fh:
                if ln.startswith("fit:"):
                    fit = ln.strip()
        vram = int(open(f"/sys/bus/pci/devices/{VII_PCI}/mem_info_vram_used").read())
        chars = int(2600 * 4.6)
        prompt = f"{200000 + ctx} " + BASE_PARA * max(1, chars // len(BASE_PARA))
        m0 = metrics()
        d, wall = chat(prompt, 128)
        m1 = metrics()
        pp = m1["llamacpp:prompt_tokens_total"] - m0["llamacpp:prompt_tokens_total"]
        pts = m1["llamacpp:prompt_seconds_total"] - m0["llamacpp:prompt_seconds_total"]
        tg = m1["llamacpp:tokens_predicted_total"] - m0["llamacpp:tokens_predicted_total"]
        tts = m1["llamacpp:tokens_predicted_seconds_total"] - m0["llamacpp:tokens_predicted_seconds_total"]
        rec = {
            "ctx": ctx,
            "prompt_tokens": pp,
            "prefill_tok_s": pp / pts if pts else None,
            "decode_tok_s": tg / tts if tts else None,
            "wall_s": wall,
            "finish_reason": d["choices"][0].get("finish_reason"),
            "vram_used_gib": vram / 2**30,
            "fit": fit,
        }
        with open(os.path.join(outdir, "sweep.jsonl"), "a") as fh:
            fh.write(json.dumps(rec) + "\n")
        pf = f"{rec['prefill_tok_s']:.1f}" if rec["prefill_tok_s"] else "n/a"
        dc = f"{rec['decode_tok_s']:.1f}" if rec["decode_tok_s"] else "n/a"
        print(f"ctx {ctx}: prompt {pp:.0f} tok -> prefill {pf} tok/s | decode {dc} tok/s | "
              f"vram {rec['vram_used_gib']:.1f} GiB | {rec['fit']}")
        p.send_signal(signal.SIGTERM)
        try:
            p.wait(timeout=20)
        except subprocess.TimeoutExpired:
            p.kill()
        logf.close()


if __name__ == "__main__":
    main()