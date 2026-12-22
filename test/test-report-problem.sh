#!/usr/bin/env bash
# test/test-report-problem.sh
# The report_problem MCP server's contract as Claude Code sees it: handshake,
# tool list, receipt and rejection rules (Phase 3 Plan 1, AC2). The failure
# log is test-report-failure-log.sh's.
DIR="$(cd "$(dirname "$0")" && pwd)"
SRV="$DIR/../orchestration/lib/report-problem-mcp.js"
FAIL=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAIL=1; }
check() { # description, jq filter over the server output in $OUT
  if printf '%s\n' "$OUT" | jq -e "$2" >/dev/null 2>&1; then pass "$1"; else fail "$1"; fi
}

# Run the server on the given lines from a scratch directory.
run() { (cd "$SCRATCH" && printf '%s\n' "$@" | node "$SRV"); }
SCRATCH="$(mktemp -d)"; trap 'rm -rf "$SCRATCH"' EXIT

call() { # id, arguments-json
  printf '{"jsonrpc":"2.0","id":%s,"method":"tools/call","params":{"name":"report_problem","arguments":%s}}' "$1" "$2"
}

OUT="$(run '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}' \
           '{"jsonrpc":"2.0","method":"notifications/initialized"}')"
[[ "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" == 1 ]] && pass "initialized notification gets no reply" || fail "initialized notification gets no reply"
check "initialize echoes version, offers tools, names helm-report" \
  '.id==1 and .result.protocolVersion=="2025-03-26" and (.result.capabilities|has("tools")) and .result.serverInfo.name=="helm-report"'
OUT="$(run '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}')"
check "initialize without a version answers 2024-11-05" '.result.protocolVersion=="2024-11-05"'

OUT="$(run '{"jsonrpc":"2.0","id":2,"method":"tools/list"}')"
check "tools/list holds exactly report_problem" '.result.tools | length==1 and .[0].name=="report_problem"'
check "the schema enum is exactly the three kinds" \
  '.result.tools[0].inputSchema.properties.kind.enum == ["missing file","bad credential","silent tool failure"]'
check "the schema requires kind and detail and caps detail at 500" \
  '.result.tools[0].inputSchema | (.required|sort)==["detail","kind"] and .properties.detail.maxLength==500 and (.properties.path.type=="string")'
check "the schema offers an optional string tried, not among the required names" \
  '.result.tools[0].inputSchema | (.properties.tried.type=="string") and ((.required|index("tried"))==null)'
check "the description defines each kind" \
  '.result.tools[0].description | contains("missing file") and contains("bad credential") and contains("silent tool failure") and contains("nobody answers")'

OUT="$(run "$(call 3 '{"kind":"missing file","detail":"nothing.txt is absent","path":"nothing.txt"}')")"
check "a valid call answers received with no isError" \
  '.id==3 and .result.content==[{"type":"text","text":"received"}] and (.result|has("isError")|not)'

for case in \
  'wrong kind|{"kind":"missing_file","detail":"x"}' \
  'wrong-case kind|{"kind":"Missing file","detail":"x"}' \
  'blank detail|{"kind":"missing file","detail":""}' \
  'whitespace detail|{"kind":"missing file","detail":"  \t "}' \
  'numeric detail|{"kind":"missing file","detail":7}' \
  'missing detail|{"kind":"missing file"}' \
  'no arguments|{}'; do
  OUT="$(run "$(call 4 "${case#*|}")")"
  check "$(echo "${case%%|*}") answers isError" '.id==4 and .result.isError==true and .result.content[0].text!="received"'
done
OUT="$(run '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"report_problem"}}')"
check "a call with no arguments key answers isError" '.result.isError==true'
OUT="$(run "$(call 6 '{"kind":"nope","detail":"SECRET-ECHO"}')")"
check "an error never echoes the input" '.result.content[0].text | contains("SECRET-ECHO") | not'

OUT="$(run '{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"other","arguments":{}}}')"
check "an unknown tool answers -32602" '.id==7 and .error.code==-32602'
OUT="$(run '{"jsonrpc":"2.0","id":8,"method":"resources/list"}')"
check "an unknown method answers -32601" '.id==8 and .error.code==-32601'
OUT="$(run '{"jsonrpc":"2.0","id":9,"method":"ping"}')"
check "ping answers an empty result" '.id==9 and .result=={}'

OUT="$(run 'this is not json' '{"jsonrpc":"2.0","id":10,"method":"ping"}')"
[[ "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" == 1 ]] && pass "a garbage line is ignored and the next request answered once" || fail "a garbage line is ignored and the next request answered once"
check "the answer after garbage is the ping" '.id==10'

exit "$FAIL"
