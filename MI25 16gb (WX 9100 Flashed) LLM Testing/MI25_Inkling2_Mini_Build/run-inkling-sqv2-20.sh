#!/bin/bash
# Inkling 2 Mini SQv2-20 on both MI25s, in the Strata web UI.
# Needs the gfx900 binary from INKLING-MI25-SETUP.md.
# Chat on this PC: http://127.0.0.1:<port>
# Leave this terminal open. Ctrl-C stops the server and unloads the cards.
# Stop any other server that is using the MI25s first.
# There is no API key. The page is bound to this machine only.
set -euo pipefail
export HIP_VISIBLE_DEVICES=0,1
root="${INKLING_ROOT:-$HOME/ai/strata-inkling}"
bin="$root/build-gfx900/strata-inkling"
model="${INKLING_MODEL_DIR:-$HOME/ai/Strata-data/models/inkling-2-mini}"
pack="$model/Inkling-2-Mini-SQv2-20.strata"
cfg="$root/inkling-sqv2-20.json"
py="${STRATA_PYTHON:-$HOME/ai/strata/.venv/bin/python}"
if [ ! -x "$bin" ]; then
  echo "Inkling is not built yet. Expected $bin" >&2
  exit 1
fi
if [ ! -f "$pack" ]; then
  echo "Inkling weights are missing. Expected $pack" >&2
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
    "--gpus",
    "0,1",
    "--max-context",
    "65536",
    "--kv",
    "fp16",
    "--draft",
    "off",
    "--parallel",
    "1"
  ],
  "cwd": "$root",
  "tokenizer": "$model/serve-tokenizer",
  "model_name": "inkling-2-mini",
  "backend": "hip",
  "drafting": "off",
  "host": "127.0.0.1",
  "log": "$root/inkling-sqv2-20.log",
  "env": {
    "HIP_VISIBLE_DEVICES": "0,1"
  },
  "open_browser": false
}
EOF
echo "Inkling 2 Mini on this PC:  http://127.0.0.1:<port>"
echo "Context 65536 tokens, fp16 KV, both MI25s."
echo "Ctrl-C stops Inkling."
cd "$root/terminal"
exec "$py" serve/server.py --engine strata --config "$cfg" --host 127.0.0.1 --port <port>
