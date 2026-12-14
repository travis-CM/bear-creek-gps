#!/usr/bin/env bash
# Web search through Obscura's built-in search (Keenable). Usage: search.sh "query"
set -euo pipefail
BIN="${OBSCURA_HOME:-$HOME/.obscura}/obscura"
[ -x "$BIN" ] || bash "$(dirname "$0")/setup.sh" >/dev/null
Q=$(python3 -c 'import json,sys;print(json.dumps(sys.argv[1]))' "$1")
PARSER=$(mktemp); cat > "$PARSER" <<'PY'
import sys, json
for l in sys.stdin:
    try: d = json.loads(l)
    except Exception: continue
    if d.get("id") == 2:
        for c in d.get("result", {}).get("content", []):
            for line in c.get("text", "").splitlines():
                try:
                    r = json.loads(line)
                    print("- " + r.get("title", "") + "\n  " + r.get("url", "") + "\n  " + r.get("snippet", "")[:300] + "\n")
                except Exception:
                    print(line)
        break
PY
(printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"s","version":"1"}}}' '{"jsonrpc":"2.0","method":"notifications/initialized"}' "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"web_search\",\"arguments\":{\"query\":$Q}}}"; sleep 15) \
 | OBSCURA_WEB_SEARCH=keenable timeout 30 "$BIN" mcp 2>/dev/null | python3 -I "$PARSER"
rm -f "$PARSER"
