#!/bin/bash
# inkling-2-mini-gufo runtime config.
# Edit values here, then restart the container. Nothing here leaks into the
# host environment; it is read only by this container's entrypoint.
#
# First boot with an empty models share: the weights below are fetched from
# Hugging Face at pinned revisions with aria2 (8 connections/file, resumable,
# SHA-256 checked) and fall back to curl if aria2 cannot be installed. Set
# AUTO_DOWNLOAD=0 to manage them yourself.
#
# The flag set mirrors kyuz0's measured best on Strix Halo (18/19 on his
# terminal-bench-mini core19 suite): context 1048576, thinking effort High
# (Gufo's model default), temperature 1 with no top-k/top-p/min-p truncation
# (Gufo's model default too -- pass no sampling flags to keep it), and
# speculation on. His run used the DSpark drafter; current Gufo refuses it
# for Inkling and DFlash2 measures 19-26% faster anyway (~94 tok/s greedy
# single user vs 78.7 DSpark, 52.3 AR; ~175 tok/s total at 8 sessions).

MODEL_DIR=/models/Inkling-2-Mini-UD-Q4_K_XL
MODEL=$MODEL_DIR/Inkling-2-Mini-UD-Q4_K_XL.gguf
MMPROJ=$MODEL_DIR/mmproj-BF16.gguf       # vision; omit below to serve text only
DRAFT=$MODEL_DIR/Inkling-2-Mini-DFlash2-Q4_K_M.gguf

CTX=262144         # 256K covers most chat/agent sessions; KV is mapped
                   # lazily as conversations grow. Raise to 1048576 (the
                   # native max) if you need the full window -- it reserves
                   # ~32 GB of state vs ~8 GB here
MAX_TOKENS=0       # 0 = generate until EOS or context full (benchmark profile;
                   # requests can override per call). Set a number to cap
SESSIONS=1         # >1 splits the context budget across warm slots; 8 was the
                   # measured multi-client sweet spot (174.6 tok/s aggregate)
SERVED_NAME=Inkling-2-Mini-UD-Q4_K_XL

# Thinking runs by default at effort high and cannot be switched off fully
# (the model usually writes a short thought regardless). For the fastest raw
# throughput, add: --think off
# Sampling is deliberately untouched: Gufo's defaults are upstream's
# (temperature 1, no truncation), which is the profile everything above was
# measured with.

AUTO_DOWNLOAD=${AUTO_DOWNLOAD:-1}
HF_REPO=unsloth/Inkling-2-Mini-GGUF
HF_REV=8078d149286eec7193795413b9e0643da6d11fa1
DRAFT_REPO=gufo-org/Inkling-2-Mini-DFlash2-GGUF
DRAFT_REV=96e03104870e60b3ac1220ed24150bba9c4eb5a6
FETCHER_READY=0

ensure_fetcher() {
  command -v aria2c >/dev/null 2>&1 && return 0
  echo "[models] installing aria2 (multi-connection downloads)"
  dnf install -y --setopt=install_weak_deps=False aria2 >/dev/null 2>&1 || true
}

fetch() { # repo rev remote-path local-path expected-bytes sha256
  local repo=$1 rev=$2 remote=$3 dest=$4 want=$5 sum=$6
  if [ -f "$dest" ] && [ "$(stat -c %s "$dest" 2>/dev/null)" = "$want" ]; then
    return 0
  fi
  local url="https://huggingface.co/$repo/resolve/$rev/$remote?download=true"
  if [ "$FETCHER_READY" = 0 ]; then ensure_fetcher; FETCHER_READY=1; fi
  echo "[models] fetching $(basename "$dest") ($((want / 1000000000)) GB)"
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
  mkdir -p "$MODEL_DIR"
  fetch "$HF_REPO" "$HF_REV" "Inkling-2-Mini-UD-Q4_K_XL.gguf" "$MODEL" 17629760736 e64276656f072e9b2197a61723667cbdb71da66a716ffd966e572c21088f3cd3 || exit 1
  fetch "$HF_REPO" "$HF_REV" "mmproj-BF16.gguf" "$MMPROJ" 641805760 2c165c78790e78a3f45a2d1e9e931083e52ee69d45ff2a0dc9c281fdf1a666e7 || exit 1
  fetch "$DRAFT_REPO" "$DRAFT_REV" "Inkling-2-Mini-DFlash2-Q4_K_M.gguf" "$DRAFT" 300207584 cdc7f89ee6e257a3639ec2a2eec202931ad83ef5c757d7885f6f32b4173ed421 || exit 1
fi

[ -f "$MODEL" ] || { echo "missing model: $MODEL (set AUTO_DOWNLOAD=1 to fetch)" >&2; exit 1; }
[ -f "$DRAFT" ] || { echo "missing drafter: $DRAFT (set AUTO_DOWNLOAD=1 to fetch)" >&2; exit 1; }

args=( serve llm
  --host 0.0.0.0
  --port 8080
  --sessions "$SESSIONS"
  --log-progress
  --model "$MODEL"
  --speculative dflash2
  --dflash-model "$DRAFT"
  --context "$CTX"
  --served-model-name "$SERVED_NAME" )
[ -f "$MMPROJ" ] && args+=( --mmproj "$MMPROJ" )
[ "$MAX_TOKENS" != 0 ] && args+=( --max-tokens "$MAX_TOKENS" )

exec gufo "${args[@]}"