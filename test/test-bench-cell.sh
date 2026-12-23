#!/bin/bash
# test/test-bench-cell.sh
# bench/lib/cell.sh runs one cell end to end: a real tmux window launched through
# the tree's own dispatch-task.sh, a stub `claude` as the worker (spends nothing),
# on a private tmux server. Covers the two end conditions (worker reports done,
# hard deadline), that the worktree is scored either way, that the record carries
# the numbers the stub's known events give, and that nothing is left behind.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
CELL="$REPO_DIR/bench/lib/cell.sh"
TASK="$REPO_DIR/bench/tasks/off-by-one"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

# Test environment: a window command runs in the tmux server's environment, which
# the cell starts, so everything below is set before the first tmux call.
SCRATCH="$(mktemp -d /tmp/bcell.XXXXXX)"
trap 'rm -rf "$SCRATCH"' EXIT
mkdir -p "$SCRATCH/home" "$SCRATCH/tmp" "$SCRATCH/tmx" "$SCRATCH/bin" "$SCRATCH/args" "$SCRATCH/out"
export HOME="$SCRATCH/home" TMPDIR="$SCRATCH/tmp" TMUX_TMPDIR="$SCRATCH/tmx"
unset TMUX
cp "$SCRIPT_DIR/fixtures/bench-stub-claude.sh" "$SCRATCH/bin/claude"
chmod +x "$SCRATCH/bin/claude"
export PATH="$SCRATCH/bin:$PATH"
export STUB_TASKS_DIR="$REPO_DIR/bench/tasks" STUB_ARGS_DIR="$SCRATCH/args"
export DISPATCH_READY_TIMEOUT=0 BENCH_LIVE=1
# only this test's own workers: the cell resolves TMPDIR with pwd -P, so match the scratch base name
WORKER_RE="$(basename "$SCRATCH")/tmp/.*bench-project/\.claude/sessions"

# nothing left behind: the scratch copy exists, TMPDIR is empty, no tmux socket,
# no worker process (their command lines hold the throwaway project's path)
check_clean() {
  local name="$1" copy="$2" i
  [ -s "$copy" ] && pass "$name: out-log copy kept in the scratch folder" || fail "$name: no out-log copy at $copy"
  [ -z "$(ls -A "$TMPDIR")" ] && pass "$name: TMPDIR is empty" || fail "$name: TMPDIR holds: $(ls -A "$TMPDIR")"
  [ -z "$(find "$TMUX_TMPDIR" -type s)" ] && pass "$name: no tmux socket left" || fail "$name: tmux socket left: $(find "$TMUX_TMPDIR" -type s)"
  for i in 1 2 3 4 5 6 7 8 9 10; do pgrep -f "$WORKER_RE" >/dev/null || break; sleep 0.3; done
  pgrep -f "$WORKER_RE" >/dev/null && fail "$name: a worker process is still running" || pass "$name: no worker process left"
}

REC="$(bash "$CELL" --tree "$REPO_DIR" --task "$TASK" --model sonnet --deadline 60 --scratch "$SCRATCH/out" --rep 1 2>"$SCRATCH/err1")"
RC=$?
[ "$RC" = 0 ] && pass "done case: cell exits 0" || { fail "done case: exit $RC"; sed 's/^/    | /' "$SCRATCH/err1"; }
echo "$REC" | jq -e '.task == "off-by-one" and .rep == 1 and .endedBy == "done"' >/dev/null \
  && pass "done case: endedBy done" || fail "done case record: $REC"
echo "$REC" | jq -e '.total > 0 and .passed == .total' >/dev/null \
  && pass "done case: every scoring test passes" || fail "done case score: $REC"
# The stub's one result event: tokens 1000 + 200 + 3000 + 500, cost 0.02, one turn.
echo "$REC" | jq -e '(.costUsd - 0.02 | fabs) < 1e-9 and .costComputable == true and .tokens == 4700 and .turns == 1
    and .models == ["claude-sonnet-5-5"] and .claudeVersion == "9.9.9-stub"
    and (.rulesFingerprint | test("^[0-9a-f]{64}$"))' >/dev/null \
  && pass "done case: cost, tokens, turns, models, version and rules fingerprint" || fail "done case fields: $REC"
check_clean "done case" "$SCRATCH/out/off-by-one-1.out.jsonl"

REC2="$(STUB_NO_DONE=1 bash "$CELL" --tree "$REPO_DIR" --task "$TASK" --model sonnet --deadline 6 --scratch "$SCRATCH/out" --rep 2 2>"$SCRATCH/err2")"
RC2=$?
[ "$RC2" = 0 ] && pass "timed-out case: cell exits 0" || { fail "timed-out case: exit $RC2"; sed 's/^/    | /' "$SCRATCH/err2"; }
echo "$REC2" | jq -e '.endedBy == "timed-out" and .wallSecs >= 5' >/dev/null \
  && pass "timed-out case: endedBy timed-out after the deadline" || fail "timed-out case record: $REC2"
echo "$REC2" | jq -e '.total > 0 and .passed == .total' >/dev/null \
  && pass "timed-out case: the worktree is scored as it stood" || fail "timed-out case score: $REC2"
echo "$REC2" | jq -e --argjson done "$REC" '(.costUsd - 0.02 | fabs) < 1e-9 and .tokens == 4700 and .turns == 1
    and .models == ["claude-sonnet-5-5"] and .rulesFingerprint == $done.rulesFingerprint' >/dev/null \
  && pass "timed-out case: the finished turn's cost is recorded, same rules fingerprint" || fail "timed-out case fields: $REC2"
check_clean "timed-out case" "$SCRATCH/out/off-by-one-2.out.jsonl"

# A live worker finishes its turn (a result event) but never runs --mark-done: the
# cell ends once the out log has been quiet for BENCH_IDLE_SECS, long before the deadline.
REC3="$(STUB_NO_DONE=1 BENCH_IDLE_SECS=3 bash "$CELL" --tree "$REPO_DIR" --task "$TASK" --model sonnet --deadline 60 --scratch "$SCRATCH/out" --rep 3 2>"$SCRATCH/err3")"
RC3=$?
[ "$RC3" = 0 ] && pass "idle case: cell exits 0" || { fail "idle case: exit $RC3"; sed 's/^/    | /' "$SCRATCH/err3"; }
echo "$REC3" | jq -e '.endedBy == "idle" and .wallSecs < 30' >/dev/null \
  && pass "idle case: endedBy idle, well before the deadline" || fail "idle case record: $REC3"
echo "$REC3" | jq -e '.total > 0 and .passed == .total and .turns == 1' >/dev/null \
  && pass "idle case: the worktree is scored, the turn's cost recorded" || fail "idle case score: $REC3"
check_clean "idle case" "$SCRATCH/out/off-by-one-3.out.jsonl"

# A live worker runs --mark-done inside its turn, so the result event (the only line
# that lists the models) lands after the done row. The cell must still record it.
REC4="$(STUB_DONE_FIRST=1 bash "$CELL" --tree "$REPO_DIR" --task "$TASK" --model sonnet --deadline 60 --scratch "$SCRATCH/out" --rep 4 2>"$SCRATCH/err4")"
echo "$REC4" | jq -e '.endedBy == "done" and .models == ["claude-sonnet-5-5"] and .turns == 2' >/dev/null \
  && pass "done before the result: models and turns are recorded" || fail "done-first record: $REC4"

# The worker's first message carries its working directory, so a random folder
# name per cell changes bytes early in that message and the prompt cache cannot
# be shared between cells of one task: every cell rewrites ~74k tokens. The three
# cells above ran the same task, so they must have run in one and the same folder.
[ "$(sort -u "$SCRATCH/args/bench-off-by-one.cwd" | wc -l | tr -d ' ')" = 1 ] \
  && pass "cells of one task run in the same working directory (shared prompt cache)" \
  || fail "working directory differs between cells: $(sort -u "$SCRATCH/args/bench-off-by-one.cwd" | tr '\n' ' ')"

echo ""
echo "Passed: $PASS_COUNT  Failed: $FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
