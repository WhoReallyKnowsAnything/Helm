#!/usr/bin/env bash
# test/test-failure-log-gate.sh
# gate_hold_run and the project's failure log (Phase 7 Plan 1, D-08, AC1, AC2): a
# human deny and a hold that reaches its deadline each add one gate denial line;
# an allow and the cap hold add none; an unwritable log changes no outcome. The
# real gate_hold_run and real hold files run, no stub.
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
FAIL=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAIL=1; }

SCRATCH="$(mktemp -d)"; trap 'rm -rf "$SCRATCH"' EXIT
ROOT="$SCRATCH/repo"; mkdir -p "$ROOT"
git -C "$ROOT" init -q -b main
git -C "$ROOT" config user.email t@example.com; git -C "$ROOT" config user.name T
echo seed > "$ROOT/seed.txt"; git -C "$ROOT" add seed.txt; git -C "$ROOT" commit -q -m seed
"$REPO_ROOT/orchestration/init/init-state-store.sh" "$ROOT" >/dev/null 2>&1
ROOT="$(cd "$ROOT" && pwd -P)"
HOLD="$ROOT/.claude/gate-holds"; mkdir -p "$HOLD"
LOG="$ROOT/.claude/failure-log.jsonl"
N=0

# hold verdict tool command deadline -> "<outcome> <return status>"; verdict "" leaves the hold unanswered.
# gate_hold_run installs traps, so it runs in a subshell.
hold() {
    N=$((N + 1))
    (
        source "$REPO_ROOT/orchestration/lib/gate-hold.sh"
        hash="$(gate_hold_op_hash "$2" "$3")"
        [ -n "$1" ] && gate_hold_decision_write "$HOLD" "id-$N" "$1" "$hash"
        gate_hold_run "$HOLD" "id-$N" worker-one "$hash" "$ROOT" "$2" "$3" "$4"
        echo "$GATE_HOLD_OUTCOME $?"
    ) 2>/dev/null
}
count() { if [ -f "$LOG" ]; then wc -l < "$LOG" | tr -d ' '; else echo 0; fi; }

RES="$(hold deny Bash 'git push origin main' 5)"
if [ "$RES" = "deny 0" ] && [ "$(count)" = 1 ] && jq -e '.kind=="gate denial" and .source=="gate" and .worker=="worker-one" and .path==null and (.detail|test("denied")) and (.tried=="Bash: git push origin main")' "$LOG" >/dev/null; then
  pass "a deny decision adds one gate denial line with the worker, the tool and the command, and the outcome stays deny"
else fail "deny: $RES $(cat "$LOG" 2>/dev/null)"; fi

RES="$(hold "" Bash 'git reset --hard' 1)"
if [ "$RES" = "deadline 0" ] && [ "$(count)" = 2 ] && tail -n 1 "$LOG" | jq -e '.kind=="gate denial" and (.detail|test("deadline")) and (.tried=="Bash: git reset --hard")' >/dev/null; then
  pass "a hold that reaches its deadline adds one gate denial line, and the outcome stays deadline"
else fail "deadline: $RES $(cat "$LOG" 2>/dev/null)"; fi

RES="$(hold allow Bash 'git status' 5)"
[ "$RES" = "allow 0" ] && [ "$(count)" = 2 ] && pass "an allow adds no line" || fail "allow: $RES lines=$(count)"

RES="$(hold deny cap 'worker over its cap' 5)"
RES2="$(hold "" cap 'worker over its cap' 1)"
[ "$RES" = "deny 0" ] && [ "$RES2" = "deadline 0" ] && [ "$(count)" = 2 ] \
  && pass "a hold with the tool name cap adds no line, denied or at its deadline" || fail "cap: $RES $RES2 lines=$(count)"

rm -f "$LOG"
WRITABLE="$(hold deny Bash 'git push' 5)"
rm -f "$LOG"; mkdir "$LOG"
BLOCKED="$(hold deny Bash 'git push' 5)"
rmdir "$LOG"
[ "$WRITABLE" = "deny 0" ] && [ "$BLOCKED" = "$WRITABLE" ] \
  && pass "with the log path a directory the hold's outcome and return status are the same" || fail "unwritable: $WRITABLE vs $BLOCKED"

rm -f "$LOG"
hold deny Bash 'echo "quoted"
second line' 5 >/dev/null
if [ "$(count)" = 1 ] && jq -e '.tried=="Bash: echo \"quoted\" second line"' "$LOG" >/dev/null; then
  pass "a command with a quote and a newline is flattened and the line still parses"
else fail "flatten: $(cat "$LOG" 2>/dev/null)"; fi

exit "$FAIL"
