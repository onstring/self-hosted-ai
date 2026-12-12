#!/usr/bin/env bash
# API keys for all vLLM models on this host (one shared key file).
# Usage: keys.sh list | add <label> | show <label> | revoke <label>
# add and revoke restart the running vllm-* services (about a minute each) unless NO_RESTART=1.
set -euo pipefail
source "$(dirname "$(readlink -f "$0")")/env.sh"
load_vllm_base
export KEY_FILE
# Log proxies re-read the key file by themselves, so only the model services restart.
export ON_CHANGE='units=$(systemctl list-units --state=active --plain --no-legend "vllm-*.service" | awk "{print \$1}" | grep -v -- "-proxy.service$");
  if [ -n "$units" ]; then sudo systemctl restart $units && echo "Restarted $units; back in about a minute."; fi'
exec "$REPO_ROOT/common/keys.sh" "$@"
