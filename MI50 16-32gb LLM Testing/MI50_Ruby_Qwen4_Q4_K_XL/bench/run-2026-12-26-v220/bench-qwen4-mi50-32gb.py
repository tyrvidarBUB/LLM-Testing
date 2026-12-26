#!/usr/bin/env python3
"""bench-qwen4-mi50-32gb.py — v2.2.0 server-probe bench round for the public record.

Model: Qwen4-35B-A3B UD-Q4_K_XL on one MI50 32 GB (Ruby gfx906 v2.2.0, live server).
Method mirrors KB §5.19/§5.14: cool-down gate (GPU0 junction <= 40 C), idle-verified
(/metrics counters static over 5 s before each probe), random sentinel prompts (defeat
prefix cache), 2 runs per probe, engine-side rates from /metrics deltas + client-side
TTFT from streaming. MTP acceptance and package power are NOT exposed on this build /
card — recorded as not measurable this round.

Probes: pp4096, pp16384 (max_tokens=1), tg128, tg512 (prompt ~64 tok).
Output: JSON lines to ~/ai/bench-runs/qwen4-mi50-32gb-20261226/run.jsonl + summary.
"""
import json, os, random, re, subprocess, time, urllib.request

# Set BENCH_BASE to the server's URL (scheme://host:port) before running;
# the record's deployment kept it on loopback with no API key.
BASE = os.environ.get("BENCH_BASE", "")
if not BASE:
    raise SystemExit("set BENCH_BASE to the server URL (scheme://host:port)")
OUT = os.path.expanduser("~/ai/bench-runs/qwen4-mi50-32gb-20261226")
os.makedirs(OUT, exist_ok=True)
LOG = open(os.path.join(OUT, "run.jsonl"), "a")

def emit(**kw):
    rec = {"t": time.strftime("%H:%M:%S")}
    rec.update(kw)
    LOG.write(json.dumps(rec) + "\n")
    LOG.flush()
    print(json.dumps(rec), flush=True)

def post(path, body, timeout=600):
    req = urllib.request.Request(BASE + path, data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read())

def get_metrics():
    with urllib.request.urlopen(BASE + "/metrics", timeout=10) as r:
        txt = r.read().decode()
    m = {}
    for line in txt.splitlines():
        if line.startswith("llamacpp:") and " " in line:
            k, v = line.rsplit(" ", 1)
            try: m[k] = float(v)
            except ValueError: pass
    return m

def junction_gpu0():
    out = subprocess.run(["rocm-smi", "-d", "0", "--showtemp"],
                         capture_output=True, text=True, timeout=15).stdout
    nums = re.findall(r"Temperature \(Sensor junction\) \(C\):\s*([0-9.]+)", out)
    return float(nums[0]) if nums else None

def idle_verified(tries=40):
    """§5.19: counters static over 5 s before probing."""
    prev = get_metrics()
    for _ in range(tries):
        time.sleep(5)
        cur = get_metrics()
        if all(abs(cur.get(k, 0) - prev.get(k, 0)) < 1e-9
               for k in ("llamacpp:prompt_tokens_total", "llamacpp:tokens_predicted_total")):
            return True
        prev = cur
    return False

def sentinel_prompt(n_tokens, seed):
    """Random hex-word text tokenized to ~n_tokens via /tokenize (calibrated once)."""
    rnd = random.Random(seed)
    def hw(k):
        return " ".join(f"{rnd.getrandbits(32):08x}" for _ in range(k))
    sample = hw(64)
    per = len(post("/tokenize", {"content": sample})["tokens"]) / 64.0
    k = max(1, int(n_tokens / per))
    text = hw(k)
    toks = post("/tokenize", {"content": text})["tokens"]
    delta = n_tokens - len(toks)
    if delta != 0:
        text = text + " " + hw(max(0, int(delta / per)))
        toks = post("/tokenize", {"content": text})["tokens"]
    return text, len(toks)

def stream_probe(name, messages, max_tokens):
    """Streaming chat completion: TTFT + client-side decode rate."""
    body = {"model": "qwen4-35b-a3b-ud-q4_k_xl", "messages": messages,
            "max_tokens": max_tokens, "stream": True, "temperature": 0}
    req = urllib.request.Request(BASE + "/v1/chat/completions", data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"})
    t0 = time.time(); ttft = None; ntok = 0; last = t0
    with urllib.request.urlopen(req, timeout=900) as r:
        for raw in r:
            line = raw.decode().strip()
            if not line.startswith("data: ") or line == "data: [DONE]":
                continue
            try: ch = json.loads(line[6:])
            except json.JSONDecodeError: continue
            delta = (ch.get("choices") or [{}])[0].get("delta") or {}
            if delta.get("content") or delta.get("reasoning_content"):
                if ttft is None: ttft = time.time()
                ntok += 1; last = time.time()
    wall = time.time() - t0
    return {"ttft_s": round(ttft - t0, 3) if ttft else None,
            "gen_tokens": ntok, "wall_s": round(wall, 2),
            "client_decode_tps": round(ntok / (wall - (ttft - t0)), 2) if ttft and wall > (ttft - t0) else None}

def probe(name, prompt_tokens, max_tokens, stream, seed):
    if not idle_verified():
        emit(probe=name, status="SKIPPED-not-idle"); return
    text, actual = sentinel_prompt(prompt_tokens, seed)
    messages = [{"role": "user", "content": text}]
    m0 = get_metrics()
    if stream:
        cl = stream_probe(name, messages, max_tokens)
    else:
        body = {"model": "qwen4-35b-a3b-ud-q4_k_xl", "messages": messages,
                "max_tokens": max_tokens, "temperature": 0}
        t0 = time.time()
        res = post("/v1/chat/completions", body)
        cl = {"wall_s": round(time.time() - t0, 2),
              "usage": res.get("usage", {})}
    m1 = get_metrics()
    d_pt = m1.get("llamacpp:prompt_tokens_total", 0) - m0.get("llamacpp:prompt_tokens_total", 0)
    d_ps = m1.get("llamacpp:prompt_seconds_total", 0) - m0.get("llamacpp:prompt_seconds_total", 0)
    d_gt = m1.get("llamacpp:tokens_predicted_total", 0) - m0.get("llamacpp:tokens_predicted_total", 0)
    d_gs = m1.get("llamacpp:tokens_predicted_seconds_total", 0) - m0.get("llamacpp:tokens_predicted_seconds_total", 0)
    emit(probe=name, run=None, prompt_tokens_sent=actual,
         engine_prompt_tokens=int(d_pt),
         engine_prefill_tps=round(d_pt / d_ps, 1) if d_ps > 0 else None,
         engine_decode_tps=round(d_gt / d_gs, 2) if d_gs > 0 else None,
         engine_gen_tokens=int(d_gt), **cl)

# ---- cool-down gate ----
emit(stage="cooldown", junction_gpu0=junction_gpu0())
for _ in range(60):
    j = junction_gpu0()
    if j is not None and j <= 40: break
    emit(stage="cooldown-wait", junction_gpu0=j); time.sleep(20)
time.sleep(60)
emit(stage="cooldown-done", junction_gpu0=junction_gpu0())

# ---- probes: 2 runs each, alternating order; per-probe seeds defeat prefix cache ----
for run in (1, 2):
    order = ["pp4096", "pp16384", "tg128", "tg512", "tg512c16k"] if run == 1 \
        else ["tg512c16k", "tg512", "tg128", "pp16384", "pp4096"]
    for name in order:
        seed = hash((name, run)) & 0xFFFFFFFF
        if name == "tg512c16k":
            probe(name, 16384, 512, stream=True, seed=seed)
        elif name.startswith("pp"):
            probe(name, int(name[2:]), 1, stream=False, seed=seed)
        else:
            probe(name, 64, int(name[2:]), stream=True, seed=seed)
        time.sleep(10)
emit(stage="done", junction_gpu0=junction_gpu0())