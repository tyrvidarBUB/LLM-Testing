#!/usr/bin/env python3
"""Parse suite3 (VII DFlash2 deep re-run, 2026-12-20) logs into summary.json
+ a human-readable table. Run after scripts/suite3.sh completes."""
import re, json, os, statistics

LOG = "~/ai/FITQ/logs/s3"
CONSOLE = "~/ai/FITQ/logs/s3-console.log"


def read(tag, ext=".log"):
    try:
        with open(os.path.join(LOG, tag + ext)) as fh:
            return fh.read()
    except OSError:
        return ""


def rates(text):
    m = re.search(r"prefill (\d+) tokens ([\d.]+) s \(([\d.]+) tok/s\)\s+"
                  r"decode (\d+) tokens ([\d.]+) s \(([\d.]+) tok/s\)", text)
    if not m:
        return None
    return {"prompt_tok": int(m.group(1)), "prefill_s": float(m.group(2)),
            "prefill_tok_s": float(m.group(3)), "gen_tok": int(m.group(4)),
            "decode_s": float(m.group(5)), "decode_tok_s": float(m.group(6))}


def dflash_stats(text):
    m = re.search(r"dflash: (\d+) cycles, ([\d.]+) drafts and ([\d.]+) accepted a cycle; "
                  r"draft ([\d.]+) ms, verify ([\d.]+) ms a cycle; confidence scale ([\d.]+)", text)
    if not m:
        return None
    return {"cycles": int(m.group(1)), "drafted": float(m.group(2)),
            "accepted": float(m.group(3)), "draft_ms": float(m.group(4)),
            "verify_ms": float(m.group(5)), "conf_scale": float(m.group(6))}


def mtp_stats(text):
    m = re.search(r"mtp depth (\d+): (\d+) cycles, ([\d.]+) drafts accepted a cycle "
                  r"\(([\d.]+) %\), ([\d.]+) tokens a cycle", text)
    if not m:
        return None
    return {"depth": int(m.group(1)), "cycles": int(m.group(2)),
            "accepted": float(m.group(3)), "accept_pct": float(m.group(4)),
            "tok_per_cycle": float(m.group(5))}


def vram_gb(text):
    m = re.search(r"g9-gen: VRAM ([\d.]+) of ([\d.]+) GB", text)
    return float(m.group(1)) if m else None


out = {}

# --- workloads three-way
out["workloads"] = {}
for p in ["chat", "code", "edit", "json", "math"]:
    out["workloads"][p] = {}
    for mode, tag in [("plain", f"{p}-plain"), ("mtp1", f"{p}-mtp1"), ("dfl", f"{p}-dfl")]:
        t = read(tag)
        rec = {"rates": rates(t), "vram_gb": vram_gb(t)}
        if mode == "dfl":
            rec["dflash"] = dflash_stats(t)
        if mode == "mtp1":
            rec["mtp"] = mtp_stats(t)
        out["workloads"][p][mode] = rec

# --- ladder
out["ladder"] = {}
for rung in ["2k6", "6k5", "13k", "26k"]:
    out["ladder"][rung] = {}
    for mode in ["plain", "dfl"]:
        t = read(f"lad-{rung}-{mode}")
        out["ladder"][rung][mode] = {"rates": rates(t), "vram_gb": vram_gb(t),
                                     "dflash": dflash_stats(t)}

# --- long decode
out["long"] = {}
for mode, tag in [("plain", "long-plain"), ("mtp1", "long-mtp1"), ("dfl", "long-dfl")]:
    t = read(tag)
    rec = {"rates": rates(t), "vram_gb": vram_gb(t)}
    if mode == "dfl":
        rec["dflash"] = dflash_stats(t)
    if mode == "mtp1":
        rec["mtp"] = mtp_stats(t)
    out["long"][mode] = rec

# --- steady 16k
t = read("steady16k")
out["steady16k"] = {"rates": rates(t), "vram_gb": vram_gb(t), "dflash": dflash_stats(t)}

# --- width + knob sweep
out["width"] = {}
for w in ["1", "2", "3", "4", "5", "6", "7", "adaptive", "lookup0"]:
    t = read(f"wid-{w}")
    out["width"][w] = {"rates": rates(t), "dflash": dflash_stats(t)}

# --- gates (g9-gen prints check results to stdout -> .txt)
out["gates"] = {"checkn": [l for l in read("gate-checkn", ".txt").splitlines() if "check-n" in l],
                "checkpf": [l for l in read("gate-checkpf", ".txt").splitlines() if "check-pf" in l]}

# --- parity / determinism
out["parity_workloads"] = read("parity-workloads", ".txt").splitlines()
out["parity_det"] = read("parity-det", ".txt").splitlines()

# --- sustain
sus = []
for line in read("sustain", ".csv").splitlines():
    parts = line.split(",")
    if len(parts) == 2:
        try:
            sus.append((int(parts[0]), float(parts[1])))
        except ValueError:
            pass
rates_s = [r for _, r in sus]
acc = []
for line in read("sustain-acc", ".txt").splitlines():
    m = re.search(r"dflash: (\d+) cycles, ([\d.]+) drafts and ([\d.]+) accepted", line)
    if m:
        acc.append({"cycles": int(m.group(1)), "drafted": float(m.group(2)),
                    "accepted": float(m.group(3))})
def mean(xs):
    return sum(xs) / len(xs) if xs else None
out["sustain"] = {
    "iterations": len(sus),
    "decode_mean": mean(rates_s), "decode_min": min(rates_s) if rates_s else None,
    "decode_max": max(rates_s) if rates_s else None,
    "decode_first3": mean(rates_s[:3]), "decode_last3": mean(rates_s[-3:]),
    "acc_first3_mean_accepted": mean([a["accepted"] for a in acc[:3]]),
    "acc_last3_mean_accepted": mean([a["accepted"] for a in acc[-3:]]),
    "acc_mean_drafts": mean([a["drafted"] for a in acc]),
}

# --- telemetry
tel = []
for line in read("telemetry", ".csv").splitlines()[1:]:
    parts = line.split(",")
    if len(parts) == 4 and parts[1]:
        tel.append({"t": float(parts[0]), "j": float(parts[1]),
                    "w": float(parts[2]), "v": int(parts[3])})
if tel:
    js = [x["j"] for x in tel]; ws = [x["w"] / 1000 for x in tel]; vs = [x["v"] for x in tel]
    out["telemetry"] = {"samples": len(tel), "junction_c_max": max(js),
                        "junction_c_last": js[-1], "power_w_avg": mean(ws),
                        "power_w_max": max(ws), "vram_max_gb": max(vs) / 1e9,
                        "trajectory_min": [
                            {"min": m,
                             "junction_c_max": max(x["j"] for x in tel if m * 60 <= x["t"] - tel[0]["t"] < (m + 1) * 60),
                             "power_w_avg": round(mean([x["w"] / 1000 for x in tel
                                                        if m * 60 <= x["t"] - tel[0]["t"] < (m + 1) * 60]))}
                            for m in range(int((tel[-1]["t"] - tel[0]["t"]) // 60) + 1)
                            if any(m * 60 <= x["t"] - tel[0]["t"] < (m + 1) * 60 for x in tel)]}

# --- phase windows from console timestamps (for per-phase telemetry)
try:
    with open(CONSOLE) as fh:
        cons = fh.read()
    stamps = re.findall(r"^-- (\S+) (\S+)$", cons, re.M)
    out["phase_windows"] = [{"tag": t, "t": s} for t, s in stamps]
except OSError:
    pass

with open(os.path.join(LOG, "summary.json"), "w") as fh:
    json.dump(out, fh, indent=1)

# --- human-readable summary
print("== WORKLOADS (n=1024, ctx 4096, greedy) ==")
print(f"{'workload':9s} {'plain':>7s} {'mtp1':>7s} {'dfl':>7s} {'dfl/plain':>9s} {'dfl/mtp1':>8s}  dfl acc/cyc  mtp1 acc%")
for p in ["chat", "code", "edit", "json", "math"]:
    w = out["workloads"][p]
    pl = w["plain"]["rates"]["decode_tok_s"] if w["plain"]["rates"] else 0
    m1 = w["mtp1"]["rates"]["decode_tok_s"] if w["mtp1"]["rates"] else 0
    df = w["dfl"]["rates"]["decode_tok_s"] if w["dfl"]["rates"] else 0
    acc = w["dfl"].get("dflash") or {}
    mtp = w["mtp1"].get("mtp") or {}
    print(f"{p:9s} {pl:7.1f} {m1:7.1f} {df:7.1f} {df/pl if pl else 0:8.2f}x "
          f"{(df/m1-1)*100 if m1 else 0:+7.1f}%  {acc.get('accepted', 0):.2f} "
          f"({acc.get('drafted', 0):.2f} drafted)  {mtp.get('accept_pct', 0):.1f}%")

print("\n== LADDER (n=1024, ctx 32768) ==")
print(f"{'rung':5s} {'plain pre':>9s} {'dfl pre':>8s} {'tap cost':>8s}  {'plain dec':>9s} {'dfl dec':>8s}  dfl acc/cyc")
for rung in ["2k6", "6k5", "13k", "26k"]:
    l = out["ladder"][rung]
    pp = l["plain"]["rates"]; dp = l["dfl"]["rates"]
    acc = l["dfl"].get("dflash") or {}
    cost = (1 - dp["prefill_tok_s"] / pp["prefill_tok_s"]) * 100 if pp and dp else 0
    print(f"{rung:5s} {pp['prefill_tok_s'] if pp else 0:9.1f} {dp['prefill_tok_s'] if dp else 0:8.1f} "
          f"{cost:+7.1f}%  {pp['decode_tok_s'] if pp else 0:9.1f} {dp['decode_tok_s'] if dp else 0:8.1f}  "
          f"{acc.get('accepted', 0):.2f}")

print("\n== LONG (n=4096) / STEADY (n=16384) ==")
for mode in ["plain", "mtp1", "dfl"]:
    r = out["long"][mode]["rates"]
    if r:
        print(f"long-{mode:6s}: {r['decode_tok_s']:.1f} tok/s ({r['gen_tok']} tok, {r['decode_s']:.1f} s)")
s = out["steady16k"]
if s["rates"]:
    print(f"steady16k dfl: {s['rates']['decode_tok_s']:.1f} tok/s ({s['rates']['gen_tok']} tok, "
          f"{s['rates']['decode_s']:.1f} s) acc/cyc {s['dflash']['accepted'] if s['dflash'] else 0:.2f} "
          f"({s['dflash']['drafted'] if s['dflash'] else 0:.2f} drafted)")

print("\n== WIDTH SWEEP (code n=256) ==")
for w, rec in out["width"].items():
    r = rec["rates"]; d = rec.get("dflash") or {}
    if r:
        print(f"W={w:9s}: {r['decode_tok_s']:6.1f} tok/s  drafted {d.get('drafted', 0):.2f}  "
              f"accepted {d.get('accepted', 0):.2f}  cycles {d.get('cycles', 0)}")

print("\n== SUSTAIN (5 min, n=512 dflash) ==")
su = out["sustain"]
print(f"{su['iterations']} iters: mean {su['decode_mean']:.1f} tok/s "
      f"(min {su['decode_min']:.1f} max {su['decode_max']:.1f}), "
      f"first3 {su['decode_first3']:.1f} -> last3 {su['decode_last3']:.1f}")
print(f"acceptance: first3 {su['acc_first3_mean_accepted']:.2f} -> last3 {su['acc_last3_mean_accepted']:.2f} "
      f"accepted/cyc (mean drafted {su['acc_mean_drafts']:.2f})")

print("\n== GATES / PARITY / DETERMINISM ==")
for l in out["gates"]["checkn"] + out["gates"]["checkpf"]:
    print(" ", l.strip())
for l in out["parity_workloads"] + out["parity_det"]:
    if l.strip():
        print(" ", l.strip())

print("\n== TELEMETRY (whole suite) ==")
t = out.get("telemetry")
if t:
    print(f"{t['samples']} samples: junction max {t['junction_c_max']:.0f} C (last {t['junction_c_last']:.0f}), "
          f"power avg {t['power_w_avg']:.0f} W max {t['power_w_max']:.0f} W, VRAM max {t['vram_max_gb']:.1f} GB")

print("\n== VRAM per mode (workloads) ==")
for p in ["chat", "code", "edit", "json", "math"]:
    w = out["workloads"][p]
    print(f"{p:9s}: plain {w['plain']['vram_gb']} / mtp1 {w['mtp1']['vram_gb']} / dfl {w['dfl']['vram_gb']} GB")