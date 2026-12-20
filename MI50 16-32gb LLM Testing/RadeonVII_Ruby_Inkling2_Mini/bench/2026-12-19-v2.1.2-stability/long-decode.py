#!/usr/bin/env python3
"""Long-decode stability: one ~4k-token generation with during-generation GPU telemetry.

Stability evidence for a single long sequence:
  - the 4096-token average decode rate vs the 128-token ladder rate (in-sequence
    drift would pull the average down),
  - junction/power/sclk/mclk sampled every 3 s from sysfs during the generation
    (thermal/clock stability; throttle is 110 C junction).

Note: per-interval decode rates are NOT measurable on this server — /metrics
blocks behind the in-flight completion (single-slot handler), so the sampler
thread only reads sysfs, which never blocks.

Usage: python3 long-decode.py <outdir> [max_tokens]
"""
import glob
import json
import os
import sys
import threading
import time
import urllib.request

BASE = "http://127.0.0.1:<port>"
ALIAS = "inkling-2-mini-iq3s"
VII_DEV_ID = "0x66af"


def vii_hwmon():
    for card in sorted(glob.glob("/sys/class/drm/card*/device")):
        try:
            with open(os.path.join(card, "device")) as fh:
                if fh.read().strip() == VII_DEV_ID:
                    hm = glob.glob(os.path.join(card, "hwmon", "hwmon*"))
                    return hm[0] if hm else None
        except OSError:
            continue
    return None


HW = vii_hwmon()


def read_sys(path):
    try:
        with open(path) as fh:
            return int(fh.read().strip())
    except (OSError, ValueError):
        return None


def gpu_sample():
    out = {}
    if HW:
        for t in os.listdir(HW):
            if t.endswith("_input"):
                lab_p = os.path.join(HW, t[:-6] + "_label")
                try:
                    with open(lab_p) as fh:
                        lab = fh.read().strip()
                except OSError:
                    continue
                v = read_sys(os.path.join(HW, t))
                if v is None:
                    continue
                if lab == "junction":
                    out["junction_c"] = v / 1000
                elif lab == "PPT":
                    out["power_w"] = v / 1_000_000  # micro-watts
                elif lab == "sclk":
                    out["sclk_mhz"] = v / 1_000_000
                elif lab == "mclk":
                    out["mclk_mhz"] = v / 1_000_000
    return out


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


def main():
    outdir = sys.argv[1]
    max_tokens = int(sys.argv[2]) if len(sys.argv) > 2 else 4096
    os.makedirs(outdir, exist_ok=True)

    prompt = ("900001 Write a long, detailed essay about the history of the Roman "
              "Empire, from the founding of Rome through the republic, the principate, "
              "the crisis of the third century, the tetrarchy, the Christianization of "
              "the empire, the split between east and west, and the fall of the west. "
              "Be thorough and cover every major period and emperor.")
    m0 = metrics()
    samples = []
    stop = threading.Event()

    def sampler():
        while not stop.is_set():
            samples.append((time.time(), gpu_sample()))
            stop.wait(3.0)

    th = threading.Thread(target=sampler, daemon=True)
    th.start()
    body = json.dumps({
        "model": ALIAS,
        "messages": [{"role": "user", "content": prompt}],
        "max_tokens": max_tokens,
        "temperature": 0,
    }).encode()
    req = urllib.request.Request(BASE + "/v1/chat/completions", data=body,
                                 headers={"Content-Type": "application/json"})
    t0 = time.time()
    with urllib.request.urlopen(req, timeout=900) as r:
        d = json.load(r)
    wall = time.time() - t0
    stop.set()
    th.join(timeout=15)
    m1 = metrics()

    pp = m1["llamacpp:prompt_tokens_total"] - m0["llamacpp:prompt_tokens_total"]
    tg = m1["llamacpp:tokens_predicted_total"] - m0["llamacpp:tokens_predicted_total"]
    tts = m1["llamacpp:tokens_predicted_seconds_total"] - m0["llamacpp:tokens_predicted_seconds_total"]

    text = d["choices"][0]["message"].get("content", "")
    rec = {
        "max_tokens": max_tokens,
        "prompt_tokens": pp,
        "decode_tokens": tg,
        "decode_tok_s_avg": tg / tts if tts else None,
        "wall_s": wall,
        "finish_reason": d["choices"][0].get("finish_reason"),
        "content_chars": len(text),
        "content_head": text[:120],
        "note": ("/metrics blocks behind the in-flight completion on this "
                 "single-slot server, so per-interval decode rates are not "
                 "measurable; stability is the 4096-token average vs the "
                 "128-token ladder rate, plus during-generation GPU telemetry."),
        "gpu_samples": len(samples),
        "junction_c_max": max((g.get("junction_c") or 0 for _, g in samples), default=None),
        "power_w_avg": (sum(g.get("power_w") or 0 for _, g in samples) / len(samples)
                        if samples else None),
        "sclk_mhz_min": min((g.get("sclk_mhz") or 0 for _, g in samples), default=None),
        "sclk_mhz_max": max((g.get("sclk_mhz") or 0 for _, g in samples), default=None),
        "mclk_mhz_min": min((g.get("mclk_mhz") or 0 for _, g in samples), default=None),
        "mclk_mhz_max": max((g.get("mclk_mhz") or 0 for _, g in samples), default=None),
    }
    with open(os.path.join(outdir, "long-decode.json"), "w") as fh:
        json.dump(rec, fh, indent=1)
    print(f"  long-decode: prompt {pp:.0f} tok, gen {tg:.0f} tok in {wall:.0f} s "
          f"-> avg {rec['decode_tok_s_avg']:.1f} tok/s, finish={rec['finish_reason']}")
    print(f"  gpu ({len(samples)} samples): junction max {rec['junction_c_max']:.0f} C | "
          f"power avg {rec['power_w_avg']:.0f} W | sclk {rec['sclk_mhz_min']:.0f}-"
          f"{rec['sclk_mhz_max']:.0f} MHz | mclk {rec['mclk_mhz_min']:.0f}-"
          f"{rec['mclk_mhz_max']:.0f} MHz")
    print(f"  content: {len(text)} chars, head={text[:60]!r}")


if __name__ == "__main__":
    main()