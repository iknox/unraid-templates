#!/bin/bash
# caveling-2-mini-gufo runtime config.
# Edit values here, then restart the container. Nothing here leaks into the
# host environment; it is read only by this container's entrypoint.
#
# First boot with an empty models share: the weights below are fetched from
# Hugging Face at pinned revisions with aria2 (8 connections/file, resumable,
# SHA-256 checked) and fall back to curl if aria2 cannot be installed. Set
# AUTO_DOWNLOAD=0 to manage them yourself.
#
# Caveling-2-Mini is Inkling-2-Mini (26B MoE, 3.4B active) with only the 168
# BF16 attention projection tensors post-trained; all 4-bit experts, router,
# loop gates, vision encoder, and the 3-layer drafter ship byte-identical to
# the base. Uses the NVFP4-attnQ8 GGUF build, which keeps all 40 NVFP4 routed
# experts native and stores attention in Q8_0 + tiny F32 conv/attn_sink tensors
# (zero BF16) so Gufo enables concurrent batching and DFlash2 speculative
# decoding on AMD Strix Halo. The drafter is Inkling-2-Mini's DFlash2 Q4_K_M
# (from gufo-org), shared byte-identical with the inkling-2-mini-gufo template.

MODEL_DIR=/models/Caveling-2-Mini-NVFP4-attnQ8
MODEL=$MODEL_DIR/Caveling-2-Mini-NVFP4-attnQ8.gguf
MMPROJ=$MODEL_DIR/mmproj-Caveling-2-Mini-BF16.gguf   # vision; omit below to serve text only
DRAFT=$MODEL_DIR/Inkling-2-Mini-DFlash2-Q4_K_M.gguf

CTX=262144         # 256K context; 1M native max if you raise it
MAX_TOKENS=0       # 0 = generate until EOS or context full (benchmark profile;
                   # requests can override per call). Set a number to cap
SESSIONS=1         # >1 splits the context budget across warm slots; 8 was the
                   # measured multi-client sweet spot for the base model
SERVED_NAME=Caveling-2-Mini-NVFP4-attnQ8

# Thinking runs by default at effort high and cannot be switched off fully
# (the model usually writes a short thought regardless). Sampling is left at
# the engine defaults (temperature 1, no truncation), matching the profile
# Caveling's benchmarks were measured with.

AUTO_DOWNLOAD=${AUTO_DOWNLOAD:-1}
HF_REPO=caveman-so/caveling-2-mini-GGUF
HF_REV=8486ba807cf223bd3fd4db19f2507da71d41bb6f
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
  fetch "$HF_REPO" "$HF_REV" "Caveling-2-Mini-NVFP4-attnQ8.gguf" "$MODEL" 17633594752 8de1d0a92d2f2e053b1ba5d17f73bce34e41b17ef1978d4573d08b02ae6902d8 || exit 1
  fetch "$HF_REPO" "$HF_REV" "mmproj-Caveling-2-Mini-BF16.gguf" "$MMPROJ" 641806400 66b78a259f81b793719c96deb93e2ea2bf14f14624b42ec1f4ecefd51dc22c47 || exit 1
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
