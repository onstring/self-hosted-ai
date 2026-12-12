#!/usr/bin/env bash
# Shows the request history for one model (written by the log proxy).
# Usage: history.sh <name> [options]      e.g. history.sh d3 -f
#   -f             show new requests as they arrive (Ctrl-C to stop)
#   -n N           show the last N requests (default 20)
#   --days N       look back N days (default 1 = today)
#   --user LABEL   only one key's requests, e.g. user2
#   --ip ADDRESS   only requests from one IP address
#   --state        also show the text that was sent
#   --show ID      one request and its response in full
#   --all          include GET requests such as /v1/models
#   --json         raw JSON lines (e.g. to pipe into jq)
set -euo pipefail
source "$(dirname "$(readlink -f "$0")")/env.sh"
[[ -n "${1:-}" && "${1:-}" != -* ]] || { sed -n '2,12p' "$0"; echo "Models: $(list_models | xargs)"; exit 1; }
load_vllm_config "$1"; shift
exec python3 -I "$VLLM_DIR/history.py" "$@"
