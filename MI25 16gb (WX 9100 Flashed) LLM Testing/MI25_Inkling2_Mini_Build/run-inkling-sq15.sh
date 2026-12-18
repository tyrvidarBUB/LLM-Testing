#!/bin/bash
# Inkling 2 Mini SQ-15 on MI25 GPU 0 only, in the Strata web UI.
# Same gfx900 binary as SQv2-20. GPU 1 is left free.
# Chat on this PC: http://127.0.0.1:<port>
# Leave this terminal open. Ctrl-C stops the server and frees GPU 0.
# There is no API key. The page is bound to this machine only.
set -euo pipefail
export HIP_VISIBLE_DEVICES=0
root="${INKLING_ROOT:-$HOME/ai/strata-inkling}"
bin="$root/build-gfx900/strata-inkling"
model="${INKLING_MODEL_DIR:-$HOME/ai/Strata-data/models/inkling-2-mini}"
pack="$model/Inkling-2-Mini-SQ-15.strata"
cfg="$root/inkling-sq15.json"
py="${STRATA_PYTHON:-$HOME/ai/strata/.venv/bin/python}"
if [ ! -x "$bin" ]; then
  echo "Inkling is not built yet. Expected $bin" >&2
  exit 1
fi
if [ ! -f "$pack" ]; then
  echo "SQ-15 weights are missing. Expected $pack" >&2
  exit 1
fi
if [ ! -x "$py" ]; then
  echo "Strata Python is missing. Expected $py" >&2
  exit 1
fi
cat >"$cfg" <<EOF
{
  "exe": "$bin",
  "arch": "inkling2_loop",
  "args": [
    "--native",
    "$pack",
    "--gpu",
    "0",
    "--max-context",
    "32768",
    "--kv",
    "fp16",
    "--draft",
    "off",
    "--parallel",
    "1"
  ],
  "cwd": "$root",
  "tokenizer": "$model/serve-tokenizer",
  "model_name": "inkling-2-mini-sq15",
  "backend": "hip",
  "drafting": "off",
  "gpu": 0,
  "host": "127.0.0.1",
  "log": "$root/inkling-sq15.log",
  "env": {
    "HIP_VISIBLE_DEVICES": "0"
  },
  "open_browser": false
}
EOF
echo "Inkling 2 Mini SQ-15 on GPU 0:  http://127.0.0.1:<port>"
echo "GPU 1 stays free. Ctrl-C stops Inkling."
cd "$root/terminal"
exec "$py" serve/server.py --engine strata --config "$cfg" --host 127.0.0.1 --port <port>
