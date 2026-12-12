#!/usr/bin/env bash
# Starts vLLM for one model. Run by the vllm-<name> systemd service that deploy.sh installs.
# Usage: start.sh <name>     (name = a file in models/, without .env)
set -euo pipefail
source "$(dirname "$(readlink -f "$0")")/env.sh"
load_vllm_config "${1:-}"

# Keep model weights and caches on the large data disk, not the root disk.
export HF_HOME="$DATA_DIR/hf-cache"
export VLLM_CACHE_ROOT="$DATA_DIR/vllm-cache"
export XDG_CACHE_HOME="$DATA_DIR/cache"

args=(serve "$MODEL" --host "$HOST" --port "$PORT" --tensor-parallel-size "$TENSOR_PARALLEL_SIZE")
[[ -n "${MAX_MODEL_LEN:-}" ]] && args+=(--max-model-len "$MAX_MODEL_LEN")
[[ -n "${MAX_NUM_SEQS:-}" ]] && args+=(--max-num-seqs "$MAX_NUM_SEQS")
args+=("${EXTRA_ARGS[@]}")

# API keys: requests to /v1/* need "Authorization: Bearer <key>". Manage with keys.sh.
if [[ -s "$KEY_FILE" ]]; then
  mapfile -t keys < <(awk 'NF && $1 !~ /^#/ {print $NF}' "$KEY_FILE")
  ((${#keys[@]})) && args+=(--api-key "${keys[@]}")
fi
[[ " ${args[*]} " == *" --api-key "* ]] \
  || echo "WARNING: no API keys in $KEY_FILE; the API is open to anyone who can reach it" >&2

exec "$DATA_DIR/.venv/bin/vllm" "${args[@]}"
