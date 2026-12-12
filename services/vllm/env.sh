# Config loading for the vLLM scripts. Source it; don't run it.
VLLM_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$VLLM_DIR/../../common/lib.sh"

# Settings shared by all models (no model chosen), e.g. for key management.
load_vllm_base() {
  load_env "$REPO_ROOT/config.local.env" "$VLLM_DIR/config.env" "$REPO_ROOT/config.env"
  KEY_FILE="${KEY_FILE:-$DATA_DIR/api-keys}"
}

list_models() {
  local f
  for f in "$VLLM_DIR"/models/*.env; do
    f="$(basename "$f" .env)"
    [[ "$f" == _* || "$f" == *.local ]] || echo "$f"
  done
}

# load_vllm_config NAME  Loads models/NAME.env plus shared settings. Most specific first:
# environment, models/NAME.local.env, config.local.env, models/NAME.env, vllm config.env, config.env.
load_vllm_config() {
  local name="${1:-}"
  if [[ -z "$name" || "$name" == _* || ! -f "$VLLM_DIR/models/$name.env" ]]; then
    die "unknown model '${name}'. Available: $(list_models | xargs)"
  fi
  NAME="$name"
  SERVICE="vllm-$name"
  load_env "$VLLM_DIR/models/$name.local.env" "$REPO_ROOT/config.local.env" \
           "$VLLM_DIR/models/$name.env" "$VLLM_DIR/config.env" "$REPO_ROOT/config.env"
  KEY_FILE="${KEY_FILE:-$DATA_DIR/api-keys}"
  [[ -n "${EXTRA_ARGS+x}" ]] || EXTRA_ARGS=()
  : "${MODEL:?MODEL missing in models/$name.env}" "${PORT:?PORT missing in models/$name.env}"
  ROUTE="${ROUTE#/}"; ROUTE="${ROUTE%/}"
  PROXY_SERVICE="vllm-$name-proxy"
  PROXY_PORT="${PROXY_PORT:-$((PORT + 1000))}"
  LOG_DIR="${LOG_DIR:-$DATA_DIR/logs/requests/$name}"
  export PORT PROXY_PORT LOG_DIR KEY_FILE LOG_MAX_BODY LOG_RETENTION_DAYS
  [[ -z "$ROUTE" || "$ROUTE" =~ ^[A-Za-z0-9._-]+$ ]] || die "ROUTE must be one path segment"
}
