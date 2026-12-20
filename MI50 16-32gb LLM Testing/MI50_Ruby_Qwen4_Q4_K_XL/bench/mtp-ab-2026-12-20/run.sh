#!/bin/bash
# mi50_mtp_ab.sh — same-window MTP-only vs DFlash2 A/B on the MI50 server path.
#
# The question: on the MI50 + UD-Q4_K_XL server stack, what does adding the
# DFlash2 drafter actually buy over the MTP head alone? The morning round
# (bench/dflash2-2026-12-20) measured DFlash2 but could not measure an MTP-only
# arm without a restart; this script takes that window.
#
# WARNING: this STOPS the g9-server serving the agent session (dflash stack,
# pid from ruby-qwen4-q4kxl-dflash.pid). The session drops until phase E
# restores the full stack via the original launcher. Expected downtime ~10-15
# min: 3 model loads + 2 benchmark arms.
#
# Method: the committed dflash_deep.py harness verbatim (sha verified against
# the repo copy) — metrics-delta rates, greedy temp 0, thinking on at template
# default, unique leading numbers on ladder prompts. Per arm: sanity, the five
# FITQ workloads (512 tok), and the ladder (short/2k6/6k5/26k, --max-prompt
# 27000) for a same-window prefill comparison. Cross-arm parity check at the end.
#
# Final state: the user's own launcher re-run detached (engine + UI :<port> +
# LAN :<port> + pidfile), engine console now persisted to logs/ab/.
#
# Safety: EXIT trap restores the dflash stack via the launcher if anything
# fails; engines are setsid'd so they outlive this script either way.
set -uo pipefail
HERE=~/ai/FITQ
LOGD=$HERE/logs/ab
mkdir -p "$LOGD"

ts() { date -Is; }
log() { echo "[$(ts)] $*"; }

BIN=~/ai/ruby-gfx906/build-v213/bin/g9-server
MODEL=~/ai/models/qwen4-35b-a3b/Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf
MMPROJ=~/ai/models/qwen4-35b-a3b/mmproj-BF16.gguf
DFLASH=~/ai/models/qwen4-35b-a3b/dflash2-Qwen4-35B-A3B-Q8_0.gguf
LAUNCHER=~/ai/run-ruby-qwen4-q4kxl-dflash.sh
PIDF=~/ai/ruby-qwen4-q4kxl-dflash.pid
HARNESS=$HERE/scripts/dflash_deep.py
PROMPTS=$HERE/scripts
PORT=18198
MI50_PCI=0000:10:00.0
ROCM=~/ai/rocm-gfx906/root/opt/rocm/core-10.0

SRV_PID=
SRVLOG=
TEL=
RESTORED=0

vram_used() { cat "/sys/bus/pci/devices/$MI50_PCI/mem_info_vram_used" 2>/dev/null || echo 0; }

wait_vram_free() { # $1 = timeout s
  local t=0
  while [ "$t" -lt "$1" ]; do
    [ "$(vram_used)" -lt 1073741824 ] && return 0
    sleep 2; t=$((t + 2))
  done
  return 1
}

port_busy() { ss -ltn | awk '{print $4}' | grep -q ":$1\$"; }

wait_port_free() { # $1 = port, $2 = timeout s
  local t=0
  while port_busy "$1" && [ "$t" -lt "$2" ]; do sleep 2; t=$((t + 2)); done
  ! port_busy "$1"
}

wait_health() { # $1 = timeout s
  local t=0
  while [ "$t" -lt "$1" ]; do
    if curl -fsS -m 5 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then return 0; fi
    sleep 5; t=$((t + 5))
    if [ $((t % 30)) -eq 0 ]; then
      log "  ...engine loading (${t}s): $(tail -1 "$SRVLOG" 2>/dev/null | cut -c1-130)"
    fi
  done
  return 1
}

engine_env() { # mirrors the launcher exactly
  export ROCM_PATH="$ROCM" HIP_PATH="$ROCM" HIP_VISIBLE_DEVICES=0
  export LD_LIBRARY_PATH="$ROCM/lib:$ROCM/lib/llvm/lib"
  export ROCBLAS_TENSILE_LIBPATH="$ROCM/lib/rocblas/library"
  unset HSA_OVERRIDE_GFX_VERSION ROCR_VISIBLE_DEVICES G9_RSPLIT
}

start_engine() { # $1 = log tag, rest = extra engine args
  local tag=$1; shift
  SRVLOG=$LOGD/$tag-server.log
  engine_env
  setsid nohup "$BIN" "$MODEL" \
    --host 127.0.0.1 --port "$PORT" --ctx 262144 --kv q8_0 --mtp auto "$@" \
    --mmproj "$MMPROJ" --alias qwen4-35b-a3b-ud-q4_k_xl \
    >> "$SRVLOG" 2>&1 < /dev/null &
  SRV_PID=$!
  log "  engine '$tag' started pid $SRV_PID (log $SRVLOG)"
}

stop_engine() {
  [ -n "$SRV_PID" ] || return 0
  log "  stopping engine pid $SRV_PID"
  kill "$SRV_PID" 2>/dev/null
  local t=0
  while kill -0 "$SRV_PID" 2>/dev/null && [ "$t" -lt 60 ]; do sleep 2; t=$((t + 2)); done
  kill -9 "$SRV_PID" 2>/dev/null
  wait "$SRV_PID" 2>/dev/null
  SRV_PID=
  if wait_vram_free 120; then log "  VRAM free ($(vram_used) B)"; else log "  WARNING: VRAM not free after 120 s ($(vram_used) B)"; fi
}

restore_via_launcher() {
  log "restoring full stack via $LAUNCHER (detached, console -> $LOGD/restored-stack-console.log)"
  [ -n "$SRV_PID" ] && kill "$SRV_PID" 2>/dev/null
  SRV_PID=
  wait_vram_free 180 || log "  WARNING: VRAM still busy at restore ($(vram_used) B)"
  wait_port_free "$PORT" 60 || log "  WARNING: port $PORT still busy at restore"
  setsid nohup bash "$LAUNCHER" >> "$LOGD/restored-stack-console.log" 2>&1 < /dev/null &
  SRVLOG=$LOGD/restored-stack-console.log
  if wait_health 1200; then log "  engine healthy via restored launcher"; return 0; fi
  log "  RESTORE FAILED — manual intervention needed: $(tail -3 "$SRVLOG" 2>/dev/null)"
  return 1
}

on_exit() {
  local rc=$?
  [ -n "$TEL" ] && kill "$TEL" 2>/dev/null
  if [ "$RESTORED" != "1" ] && ! curl -fsS -m 5 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then
    log "EXIT trap (rc=$rc): engine not healthy — best-effort restore"
    [ -n "$SRV_PID" ] && { kill -9 "$SRV_PID" 2>/dev/null; SRV_PID=; }
    wait_vram_free 120
    restore_via_launcher && RESTORED=1
  fi
  log "mi50_mtp_ab exit rc=$rc restored=$RESTORED"
}
trap on_exit EXIT

# ---------------------------------------------------------------- telemetry
cat > "$LOGD/tel.py" <<'PYEOF'
import sys, time, glob, os
out, pci = sys.argv[1], sys.argv[2]
hw = glob.glob(f"/sys/bus/pci/devices/{pci}/hwmon/hwmon*")[0]
def rd(p):
    try: return int(open(p).read().strip())
    except Exception: return 0
jt = None
for t in sorted(glob.glob(hw + "/temp*_input")):
    try:
        if open(t[:-6] + "_label").read().strip() == "junction": jt = t
    except Exception: pass
with open(out, "w") as fh:
    fh.write("epoch,junction_c,power_w,vram_used_bytes\n")
    while True:
        p = rd(hw + "/power1_average") or rd(hw + "/power1_input")
        fh.write(f"{time.time():.0f},{rd(jt)//1000 if jt else ''},{p//1000},"
                 f"{rd(f'/sys/bus/pci/devices/{pci}/mem_info_vram_used')}\n")
        fh.flush()
        time.sleep(5)
PYEOF
python3 "$LOGD/tel.py" "$LOGD/telemetry.csv" "$MI50_PCI" &
TEL=$!

log "=== MI50 MTP-only vs DFlash2 same-window A/B ==="

# ---------------------------------------------------------------- phase A
log "phase A: snapshot live dflash stack"
EPID=$(sed -n 1p "$PIDF" 2>/dev/null)
if [ -z "$EPID" ] || ! kill -0 "$EPID" 2>/dev/null; then
  EPID=$(pgrep -f "g9-server.*--port $PORT" | head -1)
fi
if [ -z "$EPID" ]; then log "ABORT: no live g9-server found on port $PORT"; exit 1; fi
mkdir -p "$LOGD/pre"
tr '\0' ' ' < "/proc/$EPID/cmdline" > "$LOGD/pre/engine-cmdline.txt"
tr '\0' '\n' < "/proc/$EPID/environ" 2>/dev/null | grep -E '^(ROCM|HIP|HSA|ROCR|G9_|LD_LIBRARY_PATH|PATH|HOME|USER|LANG|PWD)' > "$LOGD/pre/engine-env.txt"
curl -fsS -m 10 "http://127.0.0.1:$PORT/metrics" > "$LOGD/pre/metrics.txt"
curl -fsS -m 10 "http://127.0.0.1:$PORT/health" > "$LOGD/pre/health.json"
vram_used > "$LOGD/pre/vram_used_bytes"
{ echo "engine pid: $EPID"; ps -o pid,ppid,cmd -p "$EPID"; echo; echo "== pidfile =="; cat "$PIDF" 2>/dev/null; echo; echo "== ui/lan =="; pgrep -af "ruby-ui/serve.py|ruby-qwen4-q4-lan"; } > "$LOGD/pre/procs.txt" 2>&1
if ! grep -q -- '--dflash' "$LOGD/pre/engine-cmdline.txt"; then
  log "ABORT: live engine cmdline has no --dflash — wrong stack, not touching it"; exit 1
fi
if ! grep -q -- '--mtp auto' "$LOGD/pre/engine-cmdline.txt"; then
  log "ABORT: live engine cmdline lacks --mtp auto — unexpected config"; exit 1
fi
log "  live engine verified: pid $EPID, dflash stack, VRAM $(vram_used) B"
log "  HIP env of live engine: $(grep -E '^(HIP_VISIBLE_DEVICES|ROCM_PATH)' "$LOGD/pre/engine-env.txt" | tr '\n' ' ')"
log "go-delay 120 s so the agent's message delivers before the engine stops"
sleep 120

# ---------------------------------------------------------------- phase B
log "phase B: stopping the live dflash stack (AGENT SESSION DROPS NOW)"
kill "$EPID" 2>/dev/null
t=0
while kill -0 "$EPID" 2>/dev/null && [ "$t" -lt 90 ]; do sleep 2; t=$((t + 2)); done
kill -9 "$EPID" 2>/dev/null
wait "$EPID" 2>/dev/null
# the launcher's EXIT trap should have cleaned UI + LAN + pidfile; help if not
for pat in "ruby-ui/serve.py" "ruby-qwen4-q4-lan.py"; do
  pkill -f "$pat" 2>/dev/null
done
rm -f "$PIDF"
wait_vram_free 180 || log "  WARNING: VRAM not free after stack stop ($(vram_used) B)"
wait_port_free "$PORT" 60 || { log "ABORT: port $PORT still busy"; exit 1; }
wait_port_free <port> 30
wait_port_free <port> 30
log "  stack down, VRAM $(vram_used) B, ports free"

# ---------------------------------------------------------------- phase C
log "phase C: MTP-only arm (--mtp auto, no --dflash)"
start_engine mtp
if ! wait_health 1200; then log "ABORT: MTP engine never became healthy"; exit 1; fi
log "  MTP engine healthy; fit lines:"; grep -iE "vram|fit|mtp|dflash" "$SRVLOG" | head -8 | sed 's/^/    /'
python3 "$HARNESS" sanity --outdir "$LOGD/mtp" 2>&1 | sed 's/^/  /'
python3 "$HARNESS" workloads "$PROMPTS" --outdir "$LOGD/wl-mtp" 2>&1 | sed 's/^/  /'
python3 "$HARNESS" ladder mtp --outdir "$LOGD/lad-mtp" --max-prompt 27000 2>&1 | sed 's/^/  /'
curl -fsS -m 10 "http://127.0.0.1:$PORT/metrics" > "$LOGD/mtp-metrics-after.txt"
log "  MTP arm done"

# ---------------------------------------------------------------- phase D
log "phase D: DFlash2 arm (--mtp auto --dflash, launcher config)"
stop_engine
start_engine dfl --dflash "$DFLASH"
if ! wait_health 1200; then log "ABORT: dflash engine never became healthy"; exit 1; fi
log "  dflash engine healthy; fit lines:"; grep -iE "vram|fit|mtp|dflash" "$SRVLOG" | head -8 | sed 's/^/    /'
python3 "$HARNESS" sanity --outdir "$LOGD/dfl" 2>&1 | sed 's/^/  /'
python3 "$HARNESS" workloads "$PROMPTS" --outdir "$LOGD/wl-dfl" 2>&1 | sed 's/^/  /'
python3 "$HARNESS" ladder dfl --outdir "$LOGD/lad-dfl" --max-prompt 27000 2>&1 | sed 's/^/  /'
curl -fsS -m 10 "http://127.0.0.1:$PORT/metrics" > "$LOGD/dfl-metrics-after.txt"
log "  DFlash2 arm done"

log "phase D2: cross-arm parity (MTP-only vs DFlash2 replies, greedy temp 0)"
python3 - "$LOGD" <<'PYEOF' 2>&1 | sed 's/^/  /'
import json, os, sys
logd = sys.argv[1]
ok = True
for name in ["chat", "code", "edit", "json", "math"]:
    a = os.path.join(logd, "wl-mtp", f"resp-wl-{name}.json")
    b = os.path.join(logd, "wl-dfl", f"resp-wl-{name}.json")
    try:
        ma = json.load(open(a))["message"]
        mb = json.load(open(b))["message"]
    except Exception as e:
        print(f"{name}: compare failed ({e})"); ok = False; continue
    same = (ma.get("content") == mb.get("content") and
            ma.get("reasoning_content") == mb.get("reasoning_content"))
    print(f"{name}: content+reasoning {'IDENTICAL' if same else 'DIFFER'} "
          f"(content {len(ma.get('content') or '')} vs {len(mb.get('content') or '')} chars)")
    ok = ok and same
print("cross-arm parity:", "OK" if ok else "DIFFERENCES FOUND")
PYEOF

# ---------------------------------------------------------------- phase E
log "phase E: restore the full stack via the original launcher"
stop_engine
if restore_via_launcher; then
  RESTORED=1
  # verify the full stack is back
  sleep 3
  ALIAS_OK=$(curl -fsS -m 10 "http://127.0.0.1:$PORT/v1/models" 2>/dev/null | grep -c qwen4-35b-a3b-ud-q4_k_xl)
  UI_OK=$(port_busy <port> && echo yes || echo no)
  LAN_OK=$(port_busy <port> && echo yes || echo no)
  PIDF_OK=$([ -f "$PIDF" ] && echo yes || echo no)
  log "  verify: alias-listed=$ALIAS_OK ui8098=$UI_OK lan8089=$LAN_OK pidfile=$PIDF_OK vram=$(vram_used) B"
  if [ "$ALIAS_OK" -ge 1 ] && [ "$UI_OK" = yes ] && [ "$LAN_OK" = yes ] && [ "$PIDF_OK" = yes ]; then
    log "FULL STACK RESTORED — agent session can reconnect"
  else
    log "WARNING: engine healthy but stack incomplete — check $LOGD/restored-stack-console.log"
  fi
fi

[ -n "$TEL" ] && kill "$TEL" 2>/dev/null
log "=== A/B complete: MTP arm in $LOGD/wl-mtp + $LOGD/lad-mtp, DFlash2 arm in $LOGD/wl-dfl + $LOGD/lad-dfl ==="
