#!/bin/bash
# Ternary Bonsai 2.5 27B Q2_0 on one gfx900 GPU, Prism llama.cpp HIP build.
# Set HIP_VISIBLE_DEVICES to a single gfx900 index before starting.
# On a machine with only MI25s that is usually 0 or 1.
# If an MI50 (gfx906) is installed it often takes index 0. Do not pass that index.
# Do not set HSA_OVERRIDE_GFX_VERSION. Do not set GGML_VK_VISIBLE_DEVICES.
#
# Build: see BUILD.md. Binary: ~/ai/llama.cpp-prism/build-gfx900/bin/llama-server
# Weights: ~/ai/models/Ternary-Bonsai-2.5-27B-Q2_0.gguf (7673194848 bytes).
# f16 KV at 65536 tokens is 4 GiB. Do not raise -c to 131072 on a 16 GB card.
#
# Chat on this PC: http://127.0.0.1:<port>
# Started from a terminal, this window stays open.
# Ctrl-C or closing the window stops the server and releases the card.
# Pass --detach to load and return. Stop a detached server with:
#   kill $(cat ~/ai/bonsai-2.5-27b-mi25-hip.pid)
set -euo pipefail

DETACH=0
own_pid=""
if [[ $# -gt 0 ]]; then
  if [[ "$1" == "--detach" && $# -eq 1 ]]; then
    DETACH=1
  else
    echo "Usage: $0 [--detach]" >&2
    exit 1
  fi
fi

if [[ -z "${HIP_VISIBLE_DEVICES:-}" || "$HIP_VISIBLE_DEVICES" == *","* ]]; then
  echo "Set HIP_VISIBLE_DEVICES to one gfx900 GPU index." >&2
  echo "Example: HIP_VISIBLE_DEVICES=0 $0" >&2
  exit 1
fi

ROOT="${ROOT:-$HOME/ai}"
BIN="${BIN:-$ROOT/llama.cpp-prism/build-gfx900/bin}"
PY="${PY:-$ROOT/strata/.venv/lib/python3.12/site-packages}"
DEVEL="${DEVEL:-$PY/_rocm_sdk_devel}"
CORE="${CORE:-$PY/_rocm_sdk_core}"
LIBS="${LIBS:-$PY/_rocm_sdk_libraries_gfx900}"
MODEL="${MODEL:-$ROOT/models/Ternary-Bonsai-2.5-27B-Q2_0.gguf}"
LOG="${LOG:-$ROOT/bonsai-2.5-27b-mi25-hip.log}"
PIDFILE="${PIDFILE:-$ROOT/bonsai-2.5-27b-mi25-hip.pid}"
URL="http://127.0.0.1:<port>"
PORT=<port>
ALIAS="bonsai-2.5-27b"
EXPECT_BYTES=7673194848

unset GGML_VK_VISIBLE_DEVICES
unset HSA_OVERRIDE_GFX_VERSION
export ROCM_PATH="$DEVEL"
export HIP_PATH="$DEVEL"
export ROCBLAS_TENSILE_LIBPATH="$LIBS/lib/rocblas/library"
export LD_LIBRARY_PATH="$BIN:$LIBS/lib:$DEVEL/lib:$CORE/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

echo "Bonsai 2.5 27B HIP on this PC:  $URL"
echo "Context: 65536 tokens, HIP_VISIBLE_DEVICES=${HIP_VISIBLE_DEVICES}, Q2_0, text only."

if [[ ! -x "$BIN/llama-server" ]]; then
  echo "llama-server is missing at $BIN/llama-server" >&2
  echo "Build it with the commands in BUILD.md." >&2
  exit 1
fi
if [[ ! -d "$ROCBLAS_TENSILE_LIBPATH/gfx900" ]]; then
  echo "gfx900 rocBLAS kernels are missing at $ROCBLAS_TENSILE_LIBPATH/gfx900" >&2
  exit 1
fi
if [[ ! -s "$MODEL" ]]; then
  echo "Model is missing at $MODEL" >&2
  exit 1
fi
got_bytes="$(stat -c%s "$MODEL")"
if [[ "$got_bytes" -ne "$EXPECT_BYTES" ]]; then
  echo "Model is ${got_bytes} bytes. Expected ${EXPECT_BYTES}." >&2
  exit 1
fi

models_json() {
  curl -fsS --max-time 2 "$URL/v1/models" 2>/dev/null || true
}

model_up() {
  models_json | grep -q "\"id\":\"${ALIAS}\""
}

launch_server() {
  if [[ "$DETACH" -eq 1 || ! -t 1 ]]; then
    nohup "$@" >"$LOG" 2>&1 &
  else
    "$@" >"$LOG" 2>&1 &
  fi
  own_pid=$!
  echo "$own_pid" >"$PIDFILE"
}

keep_error_visible() {
  if [[ -t 0 && "$DETACH" -eq 0 ]]; then
    echo "Press Enter to close."
    read -r _ || true
  fi
}

stop_owned() {
  trap - INT TERM HUP
  if [[ -n "$own_pid" ]] && kill -0 "$own_pid" 2>/dev/null; then
    kill "$own_pid" 2>/dev/null || true
    wait "$own_pid" 2>/dev/null || true
  fi
  if [[ -f "$PIDFILE" ]] && [[ "$(cat "$PIDFILE" 2>/dev/null || true)" == "$own_pid" ]]; then
    rm -f "$PIDFILE"
  fi
  echo "Stopped."
  exit 0
}

hold_for_stop() {
  echo "This window stays open while the server runs."
  echo "Press Ctrl-C here, or close the window, to stop it and release the card."
  echo "Log: $LOG"
  trap stop_owned INT TERM HUP

  local status=0
  wait "$own_pid" || status=$?
  trap - INT TERM HUP
  if [[ -f "$PIDFILE" ]] && [[ "$(cat "$PIDFILE" 2>/dev/null || true)" == "$own_pid" ]]; then
    rm -f "$PIDFILE"
  fi
  echo "The server exited on its own (status ${status}). Last lines of $LOG:" >&2
  tail -20 "$LOG" >&2 || true
  keep_error_visible
  exit "$status"
}

if curl -fsS --max-time 2 "$URL/health" >/dev/null 2>&1 && ! model_up; then
  echo "Port ${PORT} is already serving a different model. Stop that server first." >&2
  exit 1
fi

if ! model_up; then
  if [[ -f "$PIDFILE" ]] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
    echo "Server is starting (pid $(cat "$PIDFILE")). Waiting."
  else
    echo "Starting Bonsai 2.5 27B on HIP_VISIBLE_DEVICES=${HIP_VISIBLE_DEVICES}."
    launch_server "$BIN/llama-server" \
      -m "$MODEL" \
      --host 0.0.0.0 \
      --port "$PORT" \
      --alias "$ALIAS" \
      -dev ROCm0 \
      -sm none \
      -ngl 999 \
      --fit off \
      --no-mmproj \
      -c 65536 \
      -ctk f16 \
      -ctv f16 \
      -b 512 \
      -ub 512 \
      -t 8 \
      --parallel 1 \
      --jinja \
      --reasoning-effort medium \
      --temp 1.0 \
      --top-k 20 \
      --top-p 0.95 \
      --min-p 0 \
      --flash-attn on
    if [[ "$DETACH" -eq 0 && -t 1 ]]; then
      trap stop_owned INT TERM HUP
    fi
  fi

  for _ in $(seq 1 300); do
    if model_up; then
      break
    fi
    if [[ -f "$PIDFILE" ]] && ! kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
      echo "The server exited. Last lines of $LOG:" >&2
      tail -40 "$LOG" >&2
      keep_error_visible
      exit 1
    fi
    sleep 1
  done
  if ! model_up; then
    echo "The server did not become ready. See $LOG" >&2
    tail -40 "$LOG" >&2
    keep_error_visible
    exit 1
  fi
fi

echo "Chat is at $URL"
if [[ -n "$own_pid" && "$DETACH" -eq 0 && -t 1 ]]; then
  hold_for_stop
fi
if [[ -t 1 && "$DETACH" -eq 0 ]]; then
  echo "Already running. Closing this window leaves the server up."
  echo "Stop it with: kill \$(cat $PIDFILE)"
  echo "Press Enter to close."
  read -r _ || true
else
  echo "Stop the server with: kill \$(cat $PIDFILE)"
fi
