#!/usr/bin/env bash
# test/test-failure-log.sh
# failure_log_append (Phase 7 Plan 1, D-07, AC1, AC2): one JSON line per call, the
# key order, escaping, the 200-character cut, the no-write cases and the return
# status. The real function runs, no stub.
DIR="$(cd "$(dirname "$0")" && pwd)"
FAIL=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAIL=1; }

source "$DIR/../orchestration/lib/failure-log.sh"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
ROOT="$TMP/root"; mkdir -p "$ROOT/.claude"; LOG="$ROOT/.claude/failure-log.jsonl"
lines() { if [ -f "$LOG" ]; then wc -l < "$LOG" | tr -d ' '; else echo 0; fi; }
last() { tail -n 1 "$LOG"; }

failure_log_append "$ROOT" "failed merge-review" "it broke" "a/b.txt" "w1" merge-review
if [ "$(lines)" = 1 ] && [ "$(last | jq -c 'keys_unsorted')" = '["kind","detail","path","worker","time","source"]' ] \
   && last | jq -e '.kind=="failed merge-review" and .detail=="it broke" and .path=="a/b.txt" and .worker=="w1" and .source=="merge-review" and (.time|test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"))' >/dev/null; then
  pass "one call adds one line with exactly the six keys in order, the values and an ISO UTC time"
else fail "line shape: $(cat "$LOG")"; fi

failure_log_append "$ROOT" rework "d" "" w2 dispatch "branch changes: 1 file"
[ "$(last | jq -c 'keys_unsorted')" = '["kind","detail","path","worker","time","source","tried"]' ] \
  && [ "$(last | jq -r .tried)" = "branch changes: 1 file" ] \
  && pass "a tried text adds a seventh key tried after source" || fail "tried key: $(last)"

failure_log_append "$ROOT" rework "d" "" w2 dispatch "   "
[ "$(last | jq -c 'keys_unsorted | length')" = 6 ] && pass "a blank tried adds no seventh key" || fail "blank tried: $(last)"
failure_log_append "$ROOT" rework "d" "" w2 dispatch
[ "$(last | jq -c 'keys_unsorted | length')" = 6 ] && pass "an absent tried adds no seventh key" || fail "absent tried: $(last)"

[ "$(last | jq -c .path)" = null ] && pass "an empty path is JSON null" || fail "null path: $(last)"

N="$(lines)"
failure_log_append "$ROOT" rework "say \"hi\" \\ back	tab
newline" "p\"q" 'w"1' dispatch
if [ "$(lines)" = "$((N + 1))" ] && last | jq -e '.detail=="say \"hi\" \\ back tab newline" and .path=="p\"q" and .worker=="w\"1"' >/dev/null; then
  pass "a quote, backslash, tab and newline still parse as JSON on one line"
else fail "escaping: $(last)"; fi

failure_log_append "$ROOT" rework "$(printf 'a%.0s' $(seq 1 300))" "" w dispatch "$(printf 'b%.0s' $(seq 1 300))"
[ "$(last | jq -r '(.detail|length), (.tried|length)' | tr '\n' ' ')" = "200 200 " ] \
  && pass "a 300-character detail and tried are cut to 200" || fail "cut: $(last | jq -c '[.detail,.tried]|map(length)')"

N="$(lines)"
failure_log_append "$ROOT" rework "  " "" w dispatch
failure_log_append "$ROOT" "" "d" "" w dispatch
failure_log_append "$ROOT"
[ "$(lines)" = "$N" ] && pass "a blank detail, a blank kind and no arguments add no line" || fail "no-write: $(lines) vs $N"

( set -eu; failure_log_append "$ROOT" rework "under set -eu" "" w dispatch; failure_log_append "$ROOT" ) \
  && pass "a caller under set -eu is not stopped, even with unset arguments" || fail "set -eu stopped the caller"

rm "$LOG"; mkdir "$LOG"
OUT="$( (set -eu; failure_log_append "$ROOT" rework "d" "" w dispatch; echo "rc=$?") 2>&1 )"
[ "$OUT" = "rc=0" ] && pass "with the log path a directory it returns 0 and prints nothing" || fail "directory log: $OUT"
rmdir "$LOG"

BARE="$TMP/bare"; mkdir "$BARE"
OUT="$(failure_log_append "$BARE" rework "d" "" w dispatch 2>&1; echo "rc=$?")"
[ "$OUT" = "rc=0" ] && [ ! -e "$BARE/.claude" ] \
  && pass "a root with no .claude folder returns 0, prints nothing and creates none" || fail "no .claude: $OUT"

exit "$FAIL"
