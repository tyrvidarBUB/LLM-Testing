#!/usr/bin/env python3
"""Deep test: ruby-gfx906 v2.1.3, Qwen4-35B-A3B UD-Q4_K_XL, 1x Instinct MI50 32 GB,
WITH the DFlash2 drafter (--mtp auto --dflash FILE, DraftSwitch on).

Same metrics-delta method as ../deep.py (the 2026-12-19 MTP-only run on this
card+model): prefill/decode tok/s come from the engine's own cumulative
/metrics counters around each request. Every stage prompt carries a unique
leading number so the prompt-prefix cache cannot inflate a rate. Actual
token counts are reported from the engine, never estimated.

New in this harness vs ../deep.py (DFlash2 round):
  - ladder gains a 100k rung (the 2026-12-19 report left >49.6k untested)
  - workloads: the five FITQ suite prompts (chat/code/edit/json/math) through
    the server path, greedy, 512 tokens — the DFlash2 win is workload-shaped
  - longdecode: code prompt, 4096 tokens (the DFlash2 sweet spot)
  - determinism: same prompt twice -> byte-identical content+reasoning
  - every phase also records the ruby_requests_total delta, so any stray
    request from another client during a phase is visible in the artifacts

Phases:
  sanity                 17*23 -> 391 + /health
  ladder <label>         prefill+decode stages: short / ~2.6k / ~6.5k / ~26k / ~51k / ~100k
  workloads <dir>        the five prompt files in <dir>, 512 tokens each
  longdecode <file>      one prompt file, 4096 tokens
  determinism <file>     one prompt file twice, 256 tokens, byte-compare
  reuse                  same prompt twice -> prefix-cache reuse (metrics counter)
  sustain <minutes>      continuous load with junction/power sampling

Results land as JSON + response text under --outdir.
"""
import argparse
import json
import os
import threading
import time
import urllib.request

BASE = "http://127.0.0.1:<port>"
ALIAS = "qwen4-35b-a3b-ud-q4_k_xl"
MI50_PCI = "0000:10:00.0"
DECODE_TOKENS = 128
# repeated prose tokenizes at ~4.6-4.8 chars/token; build slightly over target
CHARS_PER_TOKEN = 4.6

BASE_PARA = ("The history of the Roman Empire began in the valley of the Tiber "
             "and grew through monarchy, republic, and principate into the "
             "largest state the western world had yet seen, its laws, roads, "
             "and latin outlasting the empire that spread them. ")


def mi50_hwmon():
    import glob
    for card in sorted(glob.glob("/sys/class/drm/card*/device")):
        try:
            real = os.path.realpath(card)
        except OSError:
            continue
        if MI50_PCI in real:
            hm = glob.glob(os.path.join(card, "hwmon", "hwmon*"))
            return hm[0] if hm else None
    return None


HW = mi50_hwmon()


def read_sys(path):
    try:
        with open(path) as fh:
            return int(fh.read().strip())
    except (OSError, ValueError):
        return None


def gpu_sample():
    out = {}
    if HW:
        for t in sorted(os.listdir(HW)):
            if t.endswith("_input"):
                lab_p = os.path.join(HW, t[:-6] + "_label")
                lab = "unknown"
                try:
                    with open(lab_p) as fh:
                        lab = fh.read().strip()
                except OSError:
                    pass
                v = read_sys(os.path.join(HW, t))
                if v is not None:
                    out[lab] = v  # milli-degrees C
        # power1_* (PPT) is in micro-watts; store milli-watts like the rest
        p = read_sys(os.path.join(HW, "power1_average"))
        if p is None:
            p = read_sys(os.path.join(HW, "power1_input"))
        out["power_mw"] = p / 1000 if p is not None else None
    out["vram_used"] = read_sys(f"/sys/bus/pci/devices/{MI50_PCI}/mem_info_vram_used")
    return out


class Sampler(threading.Thread):
    def __init__(self, interval=5.0):
        super().__init__(daemon=True)
        self.interval = interval
        self.samples = []
        self.stop_evt = threading.Event()

    def run(self):
        while not self.stop_evt.is_set():
            self.samples.append((time.time(), gpu_sample()))
            self.stop_evt.wait(self.interval)

    def summary(self):
        junc = [s[1].get("junction", 0) for s in self.samples if s[1].get("junction")]
        pw = [s[1].get("power_mw", 0) for s in self.samples if s[1].get("power_mw")]
        return {
            "samples": len(self.samples),
            "junction_c_max": max(junc) / 1000 if junc else None,
            "junction_c_last": junc[-1] / 1000 if junc else None,
            "power_w_avg": sum(pw) / len(pw) / 1000 if pw else None,
            "power_w_max": max(pw) / 1000 if pw else None,
        }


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


def chat(prompt, max_tokens, timeout=900):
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


def make_prompt(n, target_tokens):
    chars = int(target_tokens * CHARS_PER_TOKEN)
    reps = max(1, chars // len(BASE_PARA))
    return f"{n} " + BASE_PARA * reps


def stage(label, n, target_tokens, outdir, max_prompt, decode_tokens=DECODE_TOKENS,
          prompt=None):
    if target_tokens > max_prompt:
        print(f"  [{label}] skipped (target {target_tokens} > max-prompt {max_prompt})")
        return None
    if prompt is None:
        prompt = make_prompt(n, target_tokens)
    m0 = metrics()
    d, wall = chat(prompt, decode_tokens)
    m1 = metrics()
    pp = m1["llamacpp:prompt_tokens_total"] - m0["llamacpp:prompt_tokens_total"]
    pts = m1["llamacpp:prompt_seconds_total"] - m0["llamacpp:prompt_seconds_total"]
    tg = m1["llamacpp:tokens_predicted_total"] - m0["llamacpp:tokens_predicted_total"]
    tts = m1["llamacpp:tokens_predicted_seconds_total"] - m0["llamacpp:tokens_predicted_seconds_total"]
    rec = {
        "label": label,
        "n": n,
        "prompt_tokens": pp,
        "prefill_tok_s": pp / pts if pts > 0 else None,
        "decode_tokens": tg,
        "decode_tok_s": tg / tts if tts > 0 else None,
        "wall_s": wall,
        "requests_delta": m1.get("ruby_requests_total", 0) - m0.get("ruby_requests_total", 0),
        "finish_reason": d["choices"][0].get("finish_reason"),
        "timings": d.get("timings"),
    }
    msg = d["choices"][0].get("message", {})
    with open(os.path.join(outdir, f"resp-{label}.json"), "w") as fh:
        json.dump({"metrics_delta": rec, "message": msg}, fh, indent=1)
    pf = f"{rec['prefill_tok_s']:.1f}" if rec["prefill_tok_s"] else "n/a"
    dc = f"{rec['decode_tok_s']:.1f}" if rec["decode_tok_s"] else "n/a"
    acc = (rec.get("timings") or {}).get("draft_accepted_per_cycle")
    ac = f"{acc:.2f}" if acc is not None else "n/a"
    print(f"  [{label}] prompt {pp:.0f} tok -> prefill {pf} tok/s | "
          f"gen {tg:.0f} tok -> decode {dc} tok/s | drafts/cycle {ac} | wall {wall:.1f} s")
    return rec


def phase_sanity(outdir):
    with urllib.request.urlopen(BASE + "/health", timeout=10) as r:
        health = json.load(r)
    # thinking is on at the template default: give reasoning room to finish
    # before the answer, or the cap is spent on reasoning_content alone
    d, wall = chat("What is 17*23? Answer with just the number.", 512)
    text = d["choices"][0]["message"].get("content", "")
    ok = "391" in text
    rec = {"health": health, "reply": text[:40], "pass": ok, "wall_s": wall,
           "finish_reason": d["choices"][0].get("finish_reason"),
           "timings": d.get("timings")}
    with open(os.path.join(outdir, "sanity.json"), "w") as fh:
        json.dump(rec, fh, indent=1)
    print(f"  sanity: health={health.get('status')} reply={text[:20]!r} "
          f"{'PASS' if ok else 'FAIL'} ({wall:.1f} s)")
    return rec


def phase_workloads(prompt_dir, outdir, decode_tokens=512):
    results = []
    for name in ["chat", "code", "edit", "json", "math"]:
        p = os.path.join(prompt_dir, f"{name}_prompt.txt")
        with open(p) as fh:
            prompt = fh.read()
        r = stage(f"wl-{name}", 300000 + hash(name) % 1000, 0, outdir, 10**9,
                  decode_tokens=decode_tokens, prompt=prompt)
        if r:
            results.append(r)
    with open(os.path.join(outdir, "workloads.json"), "w") as fh:
        json.dump(results, fh, indent=1)
    return results


def phase_longdecode(prompt_file, outdir, decode_tokens=4096):
    with open(prompt_file) as fh:
        prompt = fh.read()
    r = stage("long", 400001, 0, outdir, 10**9, decode_tokens=decode_tokens,
              prompt=prompt)
    with open(os.path.join(outdir, "longdecode.json"), "w") as fh:
        json.dump([r], fh, indent=1)
    return [r]


def phase_determinism(prompt_file, outdir, decode_tokens=256):
    with open(prompt_file) as fh:
        prompt = fh.read()
    d1, w1 = chat(prompt, decode_tokens)
    d2, w2 = chat(prompt, decode_tokens)
    m1 = d1["choices"][0]["message"]
    m2 = d2["choices"][0]["message"]
    same = (m1.get("content") == m2.get("content") and
            m1.get("reasoning_content") == m2.get("reasoning_content"))
    rec = {"prompt_file": prompt_file, "decode_tokens": decode_tokens,
           "wall_1_s": w1, "wall_2_s": w2, "byte_identical": same,
           "content_len_1": len(m1.get("content") or ""),
           "content_len_2": len(m2.get("content") or ""),
           "timings_1": d1.get("timings"), "timings_2": d2.get("timings"),
           "finish_1": d1["choices"][0].get("finish_reason"),
           "finish_2": d2["choices"][0].get("finish_reason")}
    with open(os.path.join(outdir, "determinism.json"), "w") as fh:
        json.dump(rec, fh, indent=1)
    print(f"  determinism: byte-identical={same} (content {rec['content_len_1']} tok-ish, "
          f"walls {w1:.1f}/{w2:.1f} s)")
    return rec


def phase_reuse(outdir):
    prompt = make_prompt(990001, 2600)
    m0 = metrics()
    d1, w1 = chat(prompt, 32)
    m1 = metrics()
    d2, w2 = chat(prompt, 32)
    m2 = metrics()
    pp1 = m1["llamacpp:prompt_tokens_total"] - m0["llamacpp:prompt_tokens_total"]
    pp2 = m2["llamacpp:prompt_tokens_total"] - m1["llamacpp:prompt_tokens_total"]
    pts2 = m2["llamacpp:prompt_seconds_total"] - m1["llamacpp:prompt_seconds_total"]
    reused = m2.get("ruby_prompt_tokens_reused_total", 0) - \
        m1.get("ruby_prompt_tokens_reused_total", 0)
    rec = {"first_prompt_tok": pp1, "first_wall_s": w1,
           "second_prompt_tok": pp2, "second_wall_s": w2,
           "second_prompt_seconds_total_delta": pts2,
           "second_reused_counter_delta": reused}
    with open(os.path.join(outdir, "reuse.json"), "w") as fh:
        json.dump(rec, fh, indent=1)
    print(f"  reuse: 1st {pp1:.0f} tok in {w1:.1f} s | 2nd {pp2:.0f} tok in {w2:.1f} s "
          f"(read {pts2:.2f} s) | reused counter delta: {reused:.0f}")
    return rec


def phase_sustain(minutes, outdir):
    deadline = time.time() + minutes * 60
    samp = Sampler(5.0)
    samp.start()
    it = 0
    iters = []
    while time.time() < deadline:
        it += 1
        prompt = make_prompt(700000 + it, 2600)
        m0 = metrics()
        d, wall = chat(prompt, 192, timeout=600)
        m1 = metrics()
        pp = m1["llamacpp:prompt_tokens_total"] - m0["llamacpp:prompt_tokens_total"]
        pts = m1["llamacpp:prompt_seconds_total"] - m0["llamacpp:prompt_seconds_total"]
        tg = m1["llamacpp:tokens_predicted_total"] - m0["llamacpp:tokens_predicted_total"]
        tts = m1["llamacpp:tokens_predicted_seconds_total"] - m0["llamacpp:tokens_predicted_seconds_total"]
        iters.append({"it": it, "prompt_tok": pp, "prefill_tok_s": pp / pts if pts else None,
                      "decode_tok_s": tg / tts if tts else None, "wall_s": wall,
                      "drafts_per_cycle": (d.get("timings") or {}).get("draft_accepted_per_cycle"),
                      "t": time.time()})
        print(f"  sustain it {it}: {pp:.0f} tok prefill, "
              f"{(pp / pts if pts else 0):.0f}/{(tg / tts if tts else 0):.1f} tok/s, {wall:.1f} s")
    samp.stop_evt.set()
    samp.join(timeout=10)
    s = samp.summary()
    n = len(iters)
    head = iters[:3]
    tail = iters[-3:]
    def avg(lst, k):
        vals = [x[k] for x in lst if x[k] is not None]
        return sum(vals) / len(vals) if vals else None
    rec = {
        "minutes": minutes, "iterations": n,
        "prefill_first3_avg": avg(head, "prefill_tok_s"),
        "prefill_last3_avg": avg(tail, "prefill_tok_s"),
        "decode_first3_avg": avg(head, "decode_tok_s"),
        "decode_last3_avg": avg(tail, "decode_tok_s"),
        "gpu": s,
        "trajectory": [{"t_s": round(t - samp.samples[0][0], 1),
                        "junction_c": (g.get("junction", 0) or 0) / 1000,
                        "power_w": (g.get("power_mw") or 0) / 1000}
                       for t, g in samp.samples],
    }
    with open(os.path.join(outdir, "sustain.json"), "w") as fh:
        json.dump(rec, fh, indent=1)
    jmax = f"{s['junction_c_max']:.0f}" if s["junction_c_max"] is not None else "n/a"
    pavg = f"{s['power_w_avg']:.0f}" if s["power_w_avg"] is not None else "n/a"
    pmax = f"{s['power_w_max']:.0f}" if s["power_w_max"] is not None else "n/a"
    print(f"  sustain: {n} iters | prefill {rec['prefill_first3_avg']:.0f} -> "
          f"{rec['prefill_last3_avg']:.0f} tok/s | decode {rec['decode_first3_avg']:.1f} -> "
          f"{rec['decode_last3_avg']:.1f} tok/s | junction max {jmax} C | "
          f"power avg {pavg} W max {pmax} W")
    return rec


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("phase")
    ap.add_argument("args", nargs="*")
    ap.add_argument("--outdir", required=True)
    ap.add_argument("--max-prompt", type=int, default=105000)
    a = ap.parse_args()
    os.makedirs(a.outdir, exist_ok=True)
    t_start = time.time()

    if a.phase == "sanity":
        phase_sanity(a.outdir)
    elif a.phase == "ladder":
        label = a.args[0] if a.args else "run"
        results = []
        for lab, n, tgt in [("short", 200001, 33), ("2k6", 200002, 2600),
                            ("6k5", 200003, 6500), ("26k", 200004, 26000),
                            ("51k", 200005, 51500), ("100k", 200006, 100500)]:
            r = stage(lab, n, tgt, a.outdir, a.max_prompt)
            if r:
                results.append(r)
        with open(os.path.join(a.outdir, f"ladder-{label}.json"), "w") as fh:
            json.dump(results, fh, indent=1)
    elif a.phase == "workloads":
        phase_workloads(a.args[0] if a.args else ".", a.outdir)
    elif a.phase == "longdecode":
        phase_longdecode(a.args[0], a.outdir)
    elif a.phase == "determinism":
        phase_determinism(a.args[0], a.outdir)
    elif a.phase == "reuse":
        phase_reuse(a.outdir)
    elif a.phase == "sustain":
        phase_sustain(float(a.args[0]) if a.args else 5.0, a.outdir)
    else:
        ap.error(f"unknown phase {a.phase}")
    print(f"phase {a.phase} done in {time.time() - t_start:.0f} s")


if __name__ == "__main__":
    main()
