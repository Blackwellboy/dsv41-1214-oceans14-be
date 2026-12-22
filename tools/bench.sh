#!/usr/bin/env bash
# Writing speed: different prompts for every user and every run, temperature 0, thinking off, up to 800 tokens an answer.
# Usage: tools/bench.sh [HOST] [PORT] [USERS...]     (default: 127.0.0.1 8000 1 8; about five minutes)
set -euo pipefail
HOST="${1:-127.0.0.1}"; PORT="${2:-8000}"; shift $(( $# >= 2 ? 2 : $# ))
[ $# -gt 0 ] || set -- 1 8
python3 - "http://$HOST:$PORT" "$@" <<'PY'
import json, statistics, sys, threading, time, urllib.request
url = sys.argv[1]; users = [int(u) for u in sys.argv[2:]]
model = json.load(urllib.request.urlopen(url + "/v1/models", timeout=30))["data"][0]["id"]
PROMPTS = {
    "prose": ("Write a 600-word short story about %s.", ["a lighthouse", "a night train", "a glass blower", "a lost dog",
              "a chess club", "an old ferry", "a rooftop garden", "a radio station", "a snowed-in school", "a map maker", "a bakery",
              "a river flood", "a violin shop", "a moon base", "a village election", "a desert race"]),
    "code": ("Write a complete Python module, with docstrings and unit tests, for %s.", ["an LRU cache with expiry", "a CSV parser",
             "a job queue with priorities", "a text adventure", "a bank ledger", "a trie with autocomplete", "a rate limiter",
             "a matrix class", "a calendar of events", "a markdown to HTML converter", "a maze solver", "a library catalogue",
             "a unit converter", "a tic-tac-toe player", "a log file analyser", "a recipe scaler"])}
def one(prompt, out):
    body = dict(model=model, messages=[dict(role="user", content=prompt)], max_tokens=800, temperature=0, stream=True,
                stream_options=dict(include_usage=True), enable_thinking=False)
    req = urllib.request.Request(url + "/v1/chat/completions", json.dumps(body).encode(), {"Content-Type": "application/json"})
    first = last = None; n = 0
    with urllib.request.urlopen(req, timeout=900) as r:
        for line in r:
            if not line.startswith(b"data:") or b"[DONE]" in line: continue
            d = json.loads(line[5:]); n = (d.get("usage") or {}).get("completion_tokens", n)
            if any(c.get("delta", {}).get("content") for c in d.get("choices", [])): last = time.time(); first = first or last
    out.append((n, first, last))
one("Say hello.", [])
for kind, (text, topics) in PROMPTS.items():
    for u in users:
        rates = []; tokens = 0; rounds = 5 if u == 1 else max(1, 16 // u)
        for k in range(rounds):
            out = []; ts = [threading.Thread(target=one, args=(text % topics[(k * u + i) % 16], out)) for i in range(u)]
            t = time.time(); [x.start() for x in ts]; [x.join() for x in ts]; wall = time.time() - t
            if len(out) != u or not all(o[1] and o[2] > o[1] for o in out): sys.exit("a request failed")
            tokens += sum(o[0] for o in out)
            rates.append((out[0][0] - 1) / (out[0][2] - out[0][1]) if u == 1 else sum(o[0] for o in out) / wall)
        print("%-5s %2d user%s  median %6.1f tok/s %s  (runs: %s; %d tokens)" % (kind, u, " " if u == 1 else "s", statistics.median(rates),
              "while writing" if u == 1 else "in total, reading included", ", ".join("%.1f" % r for r in rates), tokens), flush=True)
PY
