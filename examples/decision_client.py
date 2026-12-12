"""Call a Decision 3.0 model's /v1/systemone endpoint. Standard library only.

Usage:
    export D3_URL=https://<domain>      # without /v1
    export D3_API_KEY=<your key>
    python3 decision_client.py "Cannot log in to the data portal; reset email never arrives."
"""

import json
import os
import sys
import urllib.request


def decide(state: str, questions: dict, model: str = "vllm-sr/d3") -> dict:
    request = urllib.request.Request(
        os.environ["D3_URL"].rstrip("/") + "/v1/systemone",
        data=json.dumps({"model": model, "state": state, "questions": questions}).encode(),
        headers={
            "Authorization": f"Bearer {os.environ['D3_API_KEY']}",
            "Content-Type": "application/json",
        },
    )
    with urllib.request.urlopen(request, timeout=120) as response:
        return json.load(response)


if __name__ == "__main__":
    text = sys.argv[1] if len(sys.argv) > 1 else "Write a Python function that merges two sorted lists."
    result = decide(
        text,
        {
            # choice: pick one label
            "team": {
                "type": "choice",
                "instructions": "Which team should handle this?",
                "criteria": {"identity": "Login and accounts", "data": "Datasets", "other": "Anything else"},
            },
            # noul: probability of yes
            "outage": {"type": "noul", "instructions": "Does this suggest a service outage?"},
            # score: expected position on an ordered scale (criteria is a list)
            "urgency": {
                "type": "score",
                "instructions": "How urgent is this?",
                "criteria": ["trivial", "low", "medium", "high", "critical"],
            },
        },
    )
    for name, answer in result["answers"].items():
        value = answer.get("choice", answer.get("noul", answer.get("score")))
        print(f"{name}: {value} (confidence {answer['confidence']:.2f})")
