#!/usr/bin/env bash
# Starts the request log proxy for one model. Run by the vllm-<name>-proxy systemd service.
# Usage: logproxy.sh <name>
set -euo pipefail
source "$(dirname "$(readlink -f "$0")")/env.sh"
load_vllm_config "${1:-}"
exec "$DATA_DIR/.venv/bin/python" -I "$VLLM_DIR/logproxy.py"
