#!/bin/bash
# clef-flash-llama runtime config.
# Edit values here, then restart the container. This file is seeded to
# /config/start.sh on first boot by the Unraid template; edit that copy.
#
# Serves Cloudflare clef-flash (9B decision model) via llama-server on :8080
# (/v1/systemone) and a static System One tester UI on :8081.
#
# First boot with an empty models share: the GGUF below is fetched from
# Hugging Face with aria2 (8 connections, resumable, SHA-256 checked) and
# falls back to curl if aria2 cannot be installed. Set AUTO_DOWNLOAD=0 to
# manage weights yourself.

set -euo pipefail

MODEL_DIR="${MODEL_DIR:-/models/Cloudflare_clef-flash-GGUF}"
MODEL_FILE="${MODEL_FILE:-Cloudflare_clef-flash-Q4_K_M.gguf}"
MODEL="$MODEL_DIR/$MODEL_FILE"

HOST="${HOST:-0.0.0.0}"
PORT="${PORT:-8080}"
TESTER_PORT="${TESTER_PORT:-8081}"
CTX="${CTX:-8192}"
N_GPU_LAYERS="${N_GPU_LAYERS:-99}"
FLASH_ATTN="${FLASH_ATTN:-on}"
ALIAS="${ALIAS:-clef-flash}"
EXTRA_ARGS="${EXTRA_ARGS:-}"

AUTO_DOWNLOAD="${AUTO_DOWNLOAD:-1}"
HF_REPO="${HF_REPO:-bartowski/Cloudflare_clef-flash-GGUF}"
HF_REV="${HF_REV:-main}"

# Q4_K_M default (6.04 GB). Change MODEL_FILE + EXPECTED_SIZE + EXPECTED_SHA256
# together when swapping quants. See README for available quants.
EXPECTED_SIZE="${EXPECTED_SIZE:-6040541344}"
EXPECTED_SHA256="${EXPECTED_SHA256:-cf747351878a0e569fd9d6681395bd723e111f63a4f6fe6e26e7563dfdfa9b0a}"

FETCHER_READY=0

ensure_fetcher() {
  command -v aria2c >/dev/null 2>&1 && return 0
  echo "[models] installing aria2 (multi-connection downloads)"
  if command -v dnf >/dev/null 2>&1; then
    dnf install -y --setopt=install_weak_deps=False aria2 >/dev/null 2>&1 || true
  elif command -v apt-get >/dev/null 2>&1; then
    apt-get update >/dev/null 2>&1 && apt-get install -y --no-install-recommends aria2 >/dev/null 2>&1 || true
  fi
}

fetch() { # remote-path local-path expected-bytes sha256
  local remote=$1 dest=$2 want=$3 sum=$4
  if [ -f "$dest" ] && [ "$(stat -c %s "$dest" 2>/dev/null)" = "$want" ]; then
    return 0
  fi
  local url="https://huggingface.co/$HF_REPO/resolve/$HF_REV/$remote?download=true"
  if [ "$FETCHER_READY" = 0 ]; then ensure_fetcher; FETCHER_READY=1; fi
  echo "[models] fetching $(basename "$dest") ($((want / 1000000)) MB)"
  mkdir -p "$(dirname "$dest")"
  if command -v aria2c >/dev/null 2>&1; then
    ( cd "$(dirname "$dest")" && aria2c \
        -x8 -s8 -j1 -c \
        --check-integrity=true \
        --checksum="sha-256=$sum" \
        --file-allocation=none \
        --auto-file-renaming=false --allow-overwrite=true \
        --max-tries=10 --retry-wait=5 \
        --console-log-level=warn --summary-interval=30 \
        -o "$(basename "$dest")" "$url" ) \
      || { echo "[models] aria2 failed: $remote" >&2; return 1; }
  else
    echo "[models] aria2 unavailable, using curl (single connection)" >&2
    curl -fLSs --retry 5 --retry-delay 5 -C - -o "$dest" "$url" \
      || { echo "[models] download failed: $remote" >&2; return 1; }
  fi
  local got
  got=$(stat -c %s "$dest" 2>/dev/null || echo 0)
  [ "$got" = "$want" ] || { echo "[models] size mismatch: $dest (got $got, want $want)" >&2; return 1; }
}

if [ "$AUTO_DOWNLOAD" = 1 ]; then
  fetch "$MODEL_FILE" "$MODEL" "$EXPECTED_SIZE" "$EXPECTED_SHA256" || exit 1
fi

[ -f "$MODEL" ] || { echo "missing model: $MODEL (set AUTO_DOWNLOAD=1 to fetch)" >&2; exit 1; }

# Serve the static System One tester UI (luongnv89/system1, MIT).
TESTER_DIR="${TESTER_DIR:-/app/tester}"
if [ -d "$TESTER_DIR" ] && command -v python3 >/dev/null 2>&1; then
  echo "[tester] serving $TESTER_DIR on :$TESTER_PORT"
  python3 -m http.server "$TESTER_PORT" --bind "$HOST" --directory "$TESTER_DIR" >/dev/null 2>&1 &
elif [ -d "$TESTER_DIR" ] && command -v busybox >/dev/null 2>&1; then
  echo "[tester] serving $TESTER_DIR on :$TESTER_PORT (busybox httpd)"
  busybox httpd -f -p "$TESTER_PORT" -h "$TESTER_DIR" >/dev/null 2>&1 &
else
  echo "[tester] no static server available; tester UI not started" >&2
fi

# llama-server serves /v1/systemone for decision models (llama.cpp >= v0.6.0-era).
exec llama-server \
  -m "$MODEL" \
  --alias "$ALIAS" \
  --host "$HOST" \
  --port "$PORT" \
  -c "$CTX" \
  -ngl "$N_GPU_LAYERS" \
  -fa "$FLASH_ATTN" \
  $EXTRA_ARGS
