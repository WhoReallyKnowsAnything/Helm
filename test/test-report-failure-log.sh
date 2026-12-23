#!/usr/bin/env bash
# test/test-report-failure-log.sh
# Each valid report_problem call appends one line to the project's
# .claude/failure-log.jsonl, found from the worker's worktree (Phase 3 Plan 1,
# D-09, AC2). A real git repository and linked worktree; no git stub.
DIR="$(cd "$(dirname "$0")" && pwd)"
SRV="$DIR/../orchestration/lib/report-problem-mcp.js"
FAIL=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAIL=1; }

# The empty-HOME suite has no global git identity.
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
REPO="$TMP/repo"; WT="$REPO/.claude/worktrees/worker-one"; LOG="$REPO/.claude/failure-log.jsonl"
git init -q -b main "$REPO" && mkdir "$REPO/.claude" && echo x > "$REPO/f" \
  && git -C "$REPO" add f && git -C "$REPO" commit -q -m init \
  && git -C "$REPO" worktree add -q -b session/worker-one "$WT" || { echo "FAIL: fixture repository"; exit 1; }

# report <cwd> <arguments-json>: sends initialize then one call, prints the call's reply.
report() {
  printf '%s\n%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}' \
    "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"report_problem\",\"arguments\":$2}}" \
    | (cd "$1" && node "$SRV") | sed -n 2p
}
lines() { if [ -f "$LOG" ]; then wc -l < "$LOG" | tr -d ' '; else echo 0; fi; }
received() { printf '%s\n' "$1" | jq -e '.result.content[0].text=="received" and (.result|has("isError")|not)' >/dev/null 2>&1; }
iserror() { printf '%s\n' "$1" | jq -e '.result.isError==true' >/dev/null 2>&1; }

R="$(report "$WT" '{"kind":"missing file","detail":"nothing.txt is absent","path":"nothing.txt"}')"
if received "$R" && [ "$(lines)" = 1 ] && [ ! -e "$WT/.claude/failure-log.jsonl" ]; then
  pass "a valid report answers received and adds one line to the repository log, not the worktree"
else fail "valid report: $R lines=$(lines)"; fi
if jq -e '(keys|sort)==["detail","kind","path","source","time","worker"] and .kind=="missing file" and .detail=="nothing.txt is absent" and .path=="nothing.txt" and .worker=="worker-one" and .source=="report" and (.time|test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z$"))' "$LOG" >/dev/null 2>&1; then
  pass "the line holds exactly the six keys with the sent values, the worktree name as worker and a UTC time"
else fail "line shape: $(cat "$LOG")"; fi

FIRST="$(sed -n 1p "$LOG")"
report "$WT" '{"kind":"bad credential","detail":"token refused"}' >/dev/null
if [ "$(lines)" = 2 ] && [ "$(sed -n 1p "$LOG")" = "$FIRST" ] && [ "$(sed -n 2p "$LOG" | jq -c '.path')" = null ]; then
  pass "a second report appends a line, leaves the first, and an omitted path is null"
else fail "append: $(cat "$LOG")"; fi

LONG="$(printf 'a%.0s' $(seq 1 600))"
report "$WT" "{\"kind\":\"silent tool failure\",\"detail\":\"$LONG\"}" >/dev/null
[ "$(sed -n 3p "$LOG" | jq -r '.detail | length')" = 500 ] && pass "a 600-character detail is stored as 500" || fail "detail cut: $(sed -n 3p "$LOG" | jq -r '.detail | length')"

BEFORE="$(cat "$LOG")"
R1="$(report "$WT" '{"kind":"nope","detail":"x"}')"; R2="$(report "$WT" '{"kind":"missing file","detail":"  "}')"
if iserror "$R1" && iserror "$R2" && [ "$(cat "$LOG")" = "$BEFORE" ]; then
  pass "a wrong kind and a blank detail answer an error and leave the log as it was"
else fail "rejections: $R1 $R2"; fi

LONGPATH="$(printf 'p%.0s' $(seq 1 1500))"
report "$WT" "{\"kind\":\"missing file\",\"detail\":\"x\",\"path\":\"$LONGPATH\"}" >/dev/null
[ "$(tail -n 1 "$LOG" | jq -r '.path | length')" = 1024 ] && pass "a 1500-character path is stored as 1024" || fail "path cut: $(tail -n 1 "$LOG" | jq -r '.path | length')"

# The optional tried text (Phase 7, D-13): a seventh key only when given and not blank.
last() { tail -n 1 "$LOG"; }
SIX='["kind","detail","path","worker","time","source"]'
N="$(lines)"
report "$WT" '{"kind":"missing file","detail":"x"}' >/dev/null
[ "$(lines)" = "$((N + 1))" ] && [ "$(last | jq -c 'keys_unsorted')" = "$SIX" ] \
  && pass "a call without tried still adds a line with exactly the six keys" || fail "no tried: $(last)"
report "$WT" '{"kind":"missing file","detail":"x","tried":"re-ran it\ntwice   and cleaned"}' >/dev/null
[ "$(last | jq -c 'keys_unsorted')" = '["kind","detail","path","worker","time","source","tried"]' ] \
  && [ "$(last | jq -r .tried)" = "re-ran it twice and cleaned" ] \
  && pass "a call with tried adds the seventh key tried, flattened to one line" || fail "tried: $(last)"
for T in '""' '"  \n "' '7' '["a"]' 'null'; do
  report "$WT" "{\"kind\":\"missing file\",\"detail\":\"x\",\"tried\":$T}" >/dev/null
  [ "$(last | jq -c 'keys_unsorted')" = "$SIX" ] || fail "tried $T adds a seventh key: $(last)"
done
[ "$(last | jq -c 'keys_unsorted')" = "$SIX" ] && pass "a blank or non-string tried is ignored and the line keeps six keys"
TL="$(printf 'b%.0s' $(seq 1 300))"
R="$(report "$WT" "{\"kind\":\"missing file\",\"detail\":\"x\",\"tried\":\"$TL\"}")"
[ "$(last | jq -r '.tried | length')" = 200 ] && received "$R" && pass "a 300-character tried is stored as 200" || fail "tried cut: $(last | jq -r '.tried|length')"

# Append failures still give the receipt.
rm "$LOG"; mkdir "$LOG"
R="$(report "$WT" '{"kind":"missing file","detail":"x","tried":"y"}')"
received "$R" && pass "with failure-log.jsonl a directory the answer is still received" || fail "directory log: $R"
rmdir "$LOG"

NOGIT="$TMP/plain"; mkdir "$NOGIT"
R="$(report "$NOGIT" '{"kind":"missing file","detail":"x"}')"
if received "$R" && [ -z "$(find "$NOGIT" -type f)" ]; then pass "outside a git repository the answer is received and nothing is written"
else fail "no repository: $R"; fi

BARE="$TMP/bare"; git init -q "$BARE"
R="$(report "$BARE" '{"kind":"missing file","detail":"x"}')"
if received "$R" && [ ! -e "$BARE/.claude" ]; then pass "a repository with no .claude folder answers received and gets none"
else fail "no .claude: $R"; fi

exit "$FAIL"
