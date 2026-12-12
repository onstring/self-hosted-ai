#!/usr/bin/env bash
# Decision 3.0 models: one request to /v1/systemone (from https://recipes.vllm.ai/vllm-sr/d3).
# Env from test.sh: BASE, API_KEY, MODEL. Prints a one-line summary of the answers.
set -euo pipefail
curl -sf -m120 "$BASE/v1/systemone" -H "Authorization: Bearer $API_KEY" -H 'content-type: application/json' -d '{
  "model": "'"$MODEL"'",
  "state": "Write a Python function that merges two sorted lists.",
  "questions": {
    "kind": {"type": "choice", "instructions": "What kind of work is this?",
             "criteria": {"code": "Writing or fixing code", "math": "Mathematics", "chat": "Anything else"}},
    "reasoning": {"type": "noul", "instructions": "Does answering this need multi-step reasoning?"},
    "difficulty": {"type": "score", "instructions": "How hard is this task?",
                   "criteria": ["trivial", "easy", "moderate", "hard", "expert"]}
  }
}' | python3 -c '
import json, sys
answers = json.load(sys.stdin)["answers"]
values = {k: v.get("choice", v.get("noul", v.get("score"))) for k, v in answers.items()}
print(", ".join(f"{k}={v}" for k, v in values.items()))'
