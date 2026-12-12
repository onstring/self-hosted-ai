#!/usr/bin/env bash
# Manage API keys in a key file: one "<label> <key>" per line, mode 600, never in git.
# Called through a service's own keys.sh, which sets:
#   KEY_FILE    the key file
#   ON_CHANGE   optional command run after add/revoke (e.g. restart the service); skipped if NO_RESTART=1
# Usage: keys.sh list | add <label> | show <label> | revoke <label>
set -euo pipefail
: "${KEY_FILE:?KEY_FILE must be set}"
umask 077
mkdir -p "$(dirname "$KEY_FILE")"
touch "$KEY_FILE"; chmod 600 "$KEY_FILE"

changed() {
  [[ -n "${ON_CHANGE:-}" ]] || return 0
  if [[ "${NO_RESTART:-}" == 1 ]]; then echo "Not restarting; run: $ON_CHANGE"; return; fi
  bash -c "$ON_CHANGE"
}
has() { awk -v l="$1" '$1 == l {f=1} END {exit !f}' "$KEY_FILE"; }

case "${1:-list}" in
  list) awk 'NF && $1 !~ /^#/ {print $1}' "$KEY_FILE" ;;
  add)
    label="${2:?label required}"
    [[ "$label" =~ ^[A-Za-z0-9._@-]+$ ]] || { echo "Label: letters, digits, . _ @ - only" >&2; exit 1; }
    has "$label" && { echo "$label already exists" >&2; exit 1; }
    key="$(openssl rand -hex 32)"
    echo "$label $key" >> "$KEY_FILE"
    echo "$label $key"
    changed ;;
  revoke)
    label="${2:?label required}"
    has "$label" || { echo "No key labelled $label" >&2; exit 1; }
    awk -v l="$label" '$1 != l' "$KEY_FILE" > "$KEY_FILE.tmp" && mv "$KEY_FILE.tmp" "$KEY_FILE"
    echo "Revoked $label"
    changed ;;
  show) awk -v l="${2:?label required}" '$1 == l {print $2; f=1} END {exit !f}' "$KEY_FILE" ;;
  *) echo "Usage: keys.sh list | add <label> | show <label> | revoke <label>" >&2; exit 1 ;;
esac
