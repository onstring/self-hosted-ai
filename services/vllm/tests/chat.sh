#!/usr/bin/env bash
# Chat models: one short request to /v1/chat/completions.
# Env from test.sh: BASE, API_KEY, MODEL. Prints the start of the reply.
set -euo pipefail
curl -sf -m120 "$BASE/v1/chat/completions" -H "Authorization: Bearer $API_KEY" -H 'content-type: application/json' -d '{
  "model": "'"$MODEL"'",
  "messages": [{"role": "user", "content": "Reply with one word: ready"}],
  "max_tokens": 16
}' | python3 -c '
import json, sys
text = json.load(sys.stdin)["choices"][0]["message"]["content"] or ""
if not text.strip():
    sys.exit("empty reply")
print(repr(text.strip()[:60]))'
