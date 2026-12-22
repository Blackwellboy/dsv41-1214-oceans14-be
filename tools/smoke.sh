#!/usr/bin/env bash
# Quick test of an Ocean's 14 server. Usage: tools/smoke.sh [HOST] [PORT]
set -euo pipefail
python3 - "${1:-127.0.0.1}" "${2:-8000}" <<'PY'
import json, os, sys, time, urllib.request
url = "http://%s:%s" % tuple(sys.argv[1:3]); H = {"Content-Type": "application/json"}
def call(path, body=None):
    return json.load(urllib.request.urlopen(urllib.request.Request(url + path, body and json.dumps(body).encode(), H), timeout=600))
model = call("/v1/models")["data"][0]["id"]; print("model:", model); bad = 0
def ask(prompt, think, want, n=1500):
    global bad
    t = time.time()
    r = call("/v1/chat/completions", dict(model=model, messages=[dict(role="user", content=prompt)], max_tokens=n, temperature=0,
             thinking=dict(type="enabled" if think else "disabled"), enable_thinking=think))
    a = (r["choices"][0]["message"].get("content") or "").strip(); k = r["usage"]["completion_tokens"]; ok = want in a; bad += not ok
    print("--- %s\n%s (%d tokens, %.1f tok/s with reading) %s" % (prompt[:70], a[:300], k, k / (time.time() - t), "OK" if ok else "UNEXPECTED ANSWER"))
ask("What is 17 * 23? Answer with the number only.", False, "391")
ask("How many r's are in the word strawberry? Answer with the number only.", True, "3")
ask("Write a Python function that returns the n-th Fibonacci number iteratively.", False, "def ")
print("smoke test", "FAILED" if bad else "OK"); sys.exit(bad > 0)
PY
