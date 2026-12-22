#!/usr/bin/env bash
# test/test-failure-log-rework.sh
# dispatch-task.sh and the project's failure log (Phase 7 Plan 1, D-10, AC1, AC2):
# a dispatch under a label whose earlier row is dead or merged adds one rework
# line before the row is replaced. The real dispatch-task.sh runs against a
# fixture repository; tmux and claude are stubbed on PATH.
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DISPATCH="$REPO_DIR/orchestration/lib/dispatch-task.sh"
FAIL=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAIL=1; }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
ROOT="$TMP/repo"; mkdir -p "$ROOT"
git -C "$ROOT" init -q -b main
git -C "$ROOT" config user.email t@example.com; git -C "$ROOT" config user.name T
echo root > "$ROOT/README.md"; git -C "$ROOT" add README.md; git -C "$ROOT" commit -q -m initial
"$REPO_DIR/orchestration/init/init-state-store.sh" "$ROOT" >/dev/null 2>&1
ROOT="$(cd "$ROOT" && pwd -P)"; LOG="$ROOT/.claude/failure-log.jsonl"
export ORCH_PROJECT_ROOT="$ROOT" DISPATCH_READY_TIMEOUT=0

STUB="$TMP/bin"; mkdir -p "$STUB"
printf '#!/bin/bash\n[ "$1" = has-session ] && exit 1\nexit 0\n' > "$STUB/tmux"
printf '#!/bin/bash\nexit 0\n' > "$STUB/claude"
chmod +x "$STUB/tmux" "$STUB/claude"

dispatch() { (cd "$ROOT" && PATH="$STUB:$PATH" "$DISPATCH" "$@" 2>&1); }
# seed label status [title]: an earlier row, written with the library dispatch uses
seed() {
    (cd "$ROOT" && source "$REPO_DIR/orchestration/lib/session-state.sh" \
        && session_state_write "$1" "$ROOT/.claude/worktrees/$1" "$2" >/dev/null \
        && { [ -z "${3:-}" ] || session_state_set_task_title "$1" "$3" >/dev/null; })
}
count() { if [ -f "$LOG" ]; then wc -l < "$LOG" | tr -d ' '; else echo 0; fi; }

seed rw-dead dead "Old title"; git -C "$ROOT" branch session/rw-dead-orphaned-100; git -C "$ROOT" branch session/rw-dead-orphaned-200
dispatch rw-dead "New task" >/dev/null
if [ "$(count)" = 1 ] && jq -e '.kind=="rework" and .source=="dispatch" and .worker=="rw-dead" and .path==null and (.detail|test("Old title")) and (.detail|test("dead")) and (.tried=="earlier work kept on branch session/rw-dead-orphaned-200")' "$LOG" >/dev/null; then
  pass "a dispatch over a dead row adds one rework line with the old title and the latest orphaned branch"
else fail "dead: $(cat "$LOG" 2>/dev/null)"; fi

seed rw-merged merged "Merged title"
dispatch rw-merged "New task" >/dev/null
if [ "$(count)" = 2 ] && tail -n 1 "$LOG" | jq -e '.kind=="rework" and .worker=="rw-merged" and (.detail|test("merged")) and (.tried=="no earlier branch kept")' >/dev/null; then
  pass "a dispatch over a merged row adds one rework line saying no branch was kept"
else fail "merged: $(cat "$LOG" 2>/dev/null)"; fi

dispatch rw-first "First task" >/dev/null
[ "$(count)" = 2 ] && pass "a first dispatch adds no line" || fail "first dispatch: lines=$(count)"

seed rw-running running "Live"; dispatch rw-running "Again" >/dev/null
seed rw-done done "Finished"; dispatch rw-done "Again" >/dev/null
[ "$(count)" = 2 ] && pass "a dispatch over a running or done row adds no line" || fail "live rows: lines=$(count)"

# AC2: the log path a directory leaves the dispatch's status and output as they were.
seed rw-same-a dead "T"; OUT_A="$(dispatch rw-same-a "New task")"; RC_A=$?
mkdir "$LOG.d"; mv "$LOG" "$LOG.keep"; mv "$LOG.d" "$LOG"
seed rw-same-b dead "T"; OUT_B="$(dispatch rw-same-b "New task")"; RC_B=$?
if [ "$RC_A" = "$RC_B" ] && [ "$(printf '%s' "$OUT_A" | sed 's/rw-same-a/L/g')" = "$(printf '%s' "$OUT_B" | sed 's/rw-same-b/L/g')" ]; then
  pass "with the log path a directory the dispatch's exit status and output are the same"
else fail "unwritable: rc $RC_A/$RC_B"; fi

exit "$FAIL"
