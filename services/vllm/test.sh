#!/usr/bin/env bash
# Smoke tests for one deployed model: checks API keys are enforced, then runs the model's TESTS.
# Usage: test.sh <name>           local server
#        test.sh <name> public    the public HTTPS endpoint (also checks private pages are hidden)
# API_KEY overrides the key used (default: the first key in the key file).
set -euo pipefail
source "$(dirname "$(readlink -f "$0")")/env.sh"
load_vllm_config "${1:-}"

PREFIX="${ROUTE:+/$ROUTE}"
if [[ "${2:-}" == public ]]; then BASE="https://$(public_domain)$PREFIX"; else BASE="http://127.0.0.1:$PORT"; fi
API_KEY="${API_KEY:-$(awk 'NF && $1 !~ /^#/ {print $NF; exit}' "$KEY_FILE" 2>/dev/null || true)}"
export BASE API_KEY MODEL
echo "== $BASE"

FAILED=0
LOG_FILE="$LOG_DIR/$(date +%F).jsonl"
log_lines() { [[ -f "$LOG_FILE" ]] && wc -l < "$LOG_FILE" || echo 0; }
LOG_BEFORE="$(log_lines)"
code() { curl -s -m20 -o /dev/null -w '%{http_code}' "$@"; }
check() { # name expected actual
  if [[ "$3" == "$2" ]]; then echo "ok   $1 ($3)"; else echo "FAIL $1: expected $2, got $3"; FAILED=1; fi
}
check "no key rejected" 401 "$(code "$BASE/v1/models")"
check "key accepted"    200 "$(code -H "Authorization: Bearer $API_KEY" "$BASE/v1/models")"
if [[ "${2:-}" == public ]]; then
  check "/metrics hidden" 404 "$(code "$BASE/metrics")"
fi
for t in ${TESTS:-}; do
  [[ -x "$VLLM_DIR/tests/$t.sh" ]] || { echo "FAIL no test tests/$t.sh"; FAILED=1; continue; }
  if out="$("$VLLM_DIR/tests/$t.sh" 2>&1)"; then echo "ok   $t: $out"; else echo "FAIL $t: $out"; FAILED=1; fi
done
# Public /v1 requests pass through the log proxy, so each one above should be in today's log
# (the two key checks plus one per test; /metrics is answered by Caddy and never logged).
if [[ "${2:-}" == public && "${LOG_REQUESTS:-0}" == 1 ]]; then
  expected=$((2 + $(wc -w <<< "${TESTS:-}")))
  sleep 1
  check "requests logged" "$expected" "$(( $(log_lines) - LOG_BEFORE ))"
fi
exit "$FAILED"
