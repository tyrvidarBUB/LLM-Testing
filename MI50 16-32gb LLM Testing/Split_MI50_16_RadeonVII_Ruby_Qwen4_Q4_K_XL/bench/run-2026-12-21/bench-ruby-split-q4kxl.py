#!/usr/bin/env python3
"""Measure a Ruby g9-server's prefill and decode rates from its /metrics counters.

Same measurement style as the KB bench records: llamacpp:prompt_tokens_total /
llamacpp:prompt_seconds_total for prefill, llamacpp:tokens_predicted_total /
llamacpp:tokens_predicted_seconds_total for decode. A random sentinel is
appended to each prompt so the prefix cache cannot zero the delta.

Usage: bench-ruby-split-q4kxl.py [BASE_URL] [--pp N] [--tg N] [--par K]
  --pp N   prompt tokens for the prefill probe (default 4096)
  --tg N   tokens for the decode probe (default 128)
  --par K  K concurrent decode requests, aggregate throughput (default 0 = off)
"""
import json
import random
import string
import sys
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor

BASE = "http://127.0.0.1:<port>"
PP_TOKENS = 4096
TG_TOKENS = 128
PAR = 0
args = sys.argv[1:]
i = 0
while i < len(args):
    a = args[i]
    if a == "--pp":
        PP_TOKENS = int(args[i + 1]); i += 2
    elif a == "--tg":
        TG_TOKENS = int(args[i + 1]); i += 2
    elif a == "--par":
        PAR = int(args[i + 1]); i += 2
    else:
        BASE = a; i += 1


def post(path, payload, timeout=3600):
    req = urllib.request.Request(
        BASE + path, data=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json"})
    return urllib.request.urlopen(req, timeout=timeout).read()


def metrics():
    out = {}
    for line in urllib.request.urlopen(BASE + "/metrics", timeout=30).read().decode().splitlines():
        if line.startswith("llamacpp:") and not line.startswith("#"):
            k, _, v = line.partition(" ")
            out[k] = float(v)
    return out


def sentinel():
    return "".join(random.choice(string.ascii_letters) for _ in range(12))


def build_prompt(tokens):
    """~tokens of prose from the repo docs, verified against /tokenize."""
    import glob
    import os
    texts = []
    for f in sorted(glob.glob(os.path.expanduser("~/ai/ruby-gfx906-220/docs/*.md"))):
        with open(f, encoding="utf-8", errors="replace") as fh:
            texts.append(fh.read())
    blob = "\n\n".join(texts)
    chars = int(tokens * 3.6)
    for _ in range(3):
        tok = json.loads(post("/tokenize", {"content": blob[:chars]}))["tokens"]
        n = len(tok)
        if n == 0:
            break
        chars = int(chars * tokens / n)
    return blob[:chars] + "\n\n" + sentinel()


def chat(content, max_tokens):
    return post("/v1/chat/completions", {
        "messages": [{"role": "user", "content": content}],
        "max_tokens": max_tokens, "temperature": 0})


def main():
    m0 = metrics()
    prompt = build_prompt(PP_TOKENS)
    t0 = time.time()
    chat(prompt, 1)
    t1 = time.time()
    m1 = metrics()
    dpt = m1["llamacpp:prompt_tokens_total"] - m0["llamacpp:prompt_tokens_total"]
    dps = m1["llamacpp:prompt_seconds_total"] - m0["llamacpp:prompt_seconds_total"]
    pp = dpt / dps if dps > 0 else 0.0
    print(f"prefill {PP_TOKENS}: {dpt:.0f} prompt tokens in {dps:.2f} s = {pp:.1f} tok/s "
          f"(wall {t1 - t0:.1f} s)")

    short = "Explain the difference between a mutex and a semaphore in two sentences."
    m0 = metrics()
    t0 = time.time()
    chat(short, TG_TOKENS)
    t1 = time.time()
    m1 = metrics()
    dg = m1["llamacpp:tokens_predicted_total"] - m0["llamacpp:tokens_predicted_total"]
    dgs = m1["llamacpp:tokens_predicted_seconds_total"] - m0["llamacpp:tokens_predicted_seconds_total"]
    tg = dg / dgs if dgs > 0 else 0.0
    print(f"decode solo {TG_TOKENS}: {dg:.0f} tokens in {dgs:.2f} s = {tg:.1f} tok/s "
          f"(wall {t1 - t0:.1f} s)")

    if PAR > 0:
        prompts = [f"{short} Variant {k} {sentinel()}" for k in range(PAR)]
        m0 = metrics()
        t0 = time.time()
        with ThreadPoolExecutor(max_workers=PAR) as ex:
            list(ex.map(lambda p: chat(p, TG_TOKENS), prompts))
        t1 = time.time()
        m1 = metrics()
        dg = m1["llamacpp:tokens_predicted_total"] - m0["llamacpp:tokens_predicted_total"]
        wall = t1 - t0
        print(f"decode {PAR} concurrent x{TG_TOKENS}: {dg:.0f} tokens in {wall:.2f} s "
              f"= {dg / wall:.1f} tok/s aggregate")


if __name__ == "__main__":
    main()