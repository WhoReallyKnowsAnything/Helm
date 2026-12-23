#!/bin/bash
# test/test-bench-runner.sh
# bench/run.sh: the confirm step before any live spend (it prints how many workers
# it will launch and refuses to launch without BENCH_LIVE=1), the argument guards
# that sit in front of it, and the results file one stub-driven pass writes.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
RUN="$REPO_DIR/bench/run.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

# Test environment (built before the first tmux call: a window command runs in the
# tmux server's environment, which a cell starts).
SCRATCH="$(mktemp -d /tmp/brun.XXXXXX)"
trap 'rm -rf "$SCRATCH"' EXIT
mkdir -p "$SCRATCH/home" "$SCRATCH/tmp" "$SCRATCH/tmx"
export HOME="$SCRATCH/home" TMPDIR="$SCRATCH/tmp" TMUX_TMPDIR="$SCRATCH/tmx"
unset TMUX
mkdir -p "$SCRATCH/bin" "$SCRATCH/args"
cp "$SCRIPT_DIR/fixtures/bench-stub-claude.sh" "$SCRATCH/bin/claude"
chmod +x "$SCRATCH/bin/claude"
export PATH="$SCRATCH/bin:$PATH"
export STUB_TASKS_DIR="$REPO_DIR/bench/tasks" STUB_ARGS_DIR="$SCRATCH/args"
export DISPATCH_READY_TIMEOUT=0 BENCH_LIVE=1
RES="$SCRATCH/results"
SCR="$SCRATCH/scratch"

# The confirm step. These calls run without BENCH_LIVE, so they print and stop.
OUT="$(env -u BENCH_LIVE bash "$RUN" --models opus --base "$REPO_DIR" --change "$REPO_DIR" --results "$RES" --scratch "$SCR" 2>&1)"
RC=$?
[ "$RC" = 2 ] && echo "$OUT" | grep -q 'workers will launch' && echo "$OUT" | grep -q 'BENCH_LIVE=1' \
  && pass "refusal: without BENCH_LIVE=1 it prints the count and exits 2" || fail "refusal: rc=$RC out=$OUT"
[ ! -e "$RES" ] && [ ! -e "$SCR" ] && [ -z "$(find "$TMUX_TMPDIR" -type s)" ] && [ -z "$(ls -A "$TMPDIR")" ] \
  && pass "refusal: nothing launched, no folder created" || fail "refusal left something behind"

count_line() { env -u BENCH_LIVE bash "$RUN" --base "$REPO_DIR" --change "$REPO_DIR" --results "$RES" --scratch "$SCR" "$@" 2>&1 | grep 'workers will launch'; }
count_line --tasks off-by-one,docstring --reps 2 --models opus,sonnet | grep -q '^bench: 16 workers will launch' \
  && pass "count: 2 tasks x 2 reps x 2 variants x 2 models = 16 workers" || fail "count line: $(count_line --tasks off-by-one,docstring --reps 2 --models opus,sonnet)"
count_line --tasks off-by-one,docstring --reps 2 --models opus,sonnet --only change | grep -q '^bench: 8 workers will launch' \
  && pass "count: --only change halves it to 8" || fail "only-change count line"

# A tree with no ergo-route.sh: Ergo is not set up, so its workers are not counted.
git init -q "$SCRATCH/noergo" && mkdir -p "$SCRATCH/noergo/orchestration/lib" && : > "$SCRATCH/noergo/orchestration/lib/dispatch-task.sh"
OUT="$(env -u BENCH_LIVE bash "$RUN" --base "$SCRATCH/noergo" --change "$SCRATCH/noergo" --tasks off-by-one --models opus,ergo --results "$RES" --scratch "$SCR" 2>&1)"
echo "$OUT" | grep -q '^bench: 2 workers will launch' \
  && pass "count: skipped Ergo workers are not counted" || fail "ergo-skipped count: $OUT"

for bad in "--models gpt" "--models opus --tasks nope"; do
  # shellcheck disable=SC2086
  env -u BENCH_LIVE bash "$RUN" --base "$REPO_DIR" --change "$REPO_DIR" $bad >/dev/null 2>&1
  [ "$?" = 2 ] && pass "bad argument ($bad): exit 2" || fail "bad argument ($bad) did not exit 2"
done
env -u BENCH_LIVE bash "$RUN" --models opus --base "$SCRATCH" --change "$REPO_DIR" >/dev/null 2>&1
[ "$?" = 2 ] && pass "bad argument (--base not a git tree): exit 2" || fail "--base not a git tree did not exit 2"

# Case A: the full pass. Two throwaway Helm trees, the second with one line more
# in its worker prompt; the stub applies each task's reference solution.
mk_tree() {
  mkdir -p "$1" && cp -R "$REPO_DIR/orchestration" "$1/orchestration" || return 1
  [ -z "${2-}" ] || printf '%s\n' "$2" >> "$1/orchestration/prompts/worker-dependency-awareness.md"
  ( cd "$1" && git init -q -b main \
    && git add -A \
    && GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid \
       GIT_AUTHOR_DATE='2026-01-01T00:00:00+0000' GIT_COMMITTER_DATE='2026-01-01T00:00:00+0000' \
       git -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q -m tree )
}
mk_tree "$SCRATCH/tree-base" || fail "build base tree"
mk_tree "$SCRATCH/tree-change" "One more line for the change tree." || fail "build change tree"
BASE_SHA="$(git -C "$SCRATCH/tree-base" rev-parse HEAD)"
CHANGE_SHA="$(git -C "$SCRATCH/tree-change" rev-parse HEAD)"
CHANGE_HASH="$(bash "$REPO_DIR/bench/lib/prompt-hash.sh" --root "$SCRATCH/tree-change" | jq -r '.parts[] | select(.name=="worker-prompt") | .sha256')"
BASE_HASH="$(bash "$REPO_DIR/bench/lib/prompt-hash.sh" --root "$SCRATCH/tree-base" | jq -r '.parts[] | select(.name=="worker-prompt") | .sha256')"
KEY="${BASE_SHA:0:12}-${CHANGE_SHA:0:12}-${CHANGE_HASH:0:12}"

bash "$RUN" --models sonnet --only change --deadline 60 --base "$SCRATCH/tree-base" --change "$SCRATCH/tree-change" \
  --results "$RES/a" --scratch "$SCR/a" >"$SCRATCH/a.out" 2>"$SCRATCH/a.err"
RC=$?
F="$RES/a/$KEY/sonnet-change.json"
[ "$RC" = 0 ] && [ -f "$F" ] && [ "$(ls "$RES/a" | wc -l | tr -d ' ')" = 1 ] && [ "$(ls "$RES/a/$KEY" | wc -l | tr -d ' ')" = 1 ] \
  && pass "case A: one results file, in the key folder named by the three 12-character prefixes" \
  || { fail "case A: rc=$RC key=$KEY files=$(find "$RES/a" -type f)"; sed 's/^/    | /' "$SCRATCH/a.err" | tail -15; }
N_TASKS="$(grep -c . "$REPO_DIR/bench/tasks.txt")"
jq -e --argjson n "$N_TASKS" '(.tasks | length) == $n and all(.tasks[]; .passed == .total and .total > 0)
    and .aggregate.passed == .aggregate.total and .aggregate.total > 0' "$F" >/dev/null \
  && pass "case A: every task scores 100% (stub applies the reference)" || fail "case A scores: $(jq -c .aggregate "$F" 2>&1)"
jq -e --argjson n "$N_TASKS" 'all(.tasks[]; (.costUsd - 0.02 | fabs) < 1e-9 and .tokens == 4700 and .turns == 1)
    and (.aggregate.costUsd - 0.02 * $n | fabs) < 1e-6 and .aggregate.tokens == 4700 * $n and .aggregate.turns == $n' "$F" >/dev/null \
  && pass "case A: cost, tokens and turns are the stub's, per cell and summed" || fail "case A numbers: $(jq -c '.aggregate' "$F")"
jq -e --arg bs "$BASE_SHA" --arg cs "$CHANGE_SHA" --arg bh "$BASE_HASH" --arg ch "$CHANGE_HASH" \
  '.schema == 1 and .variant == "change" and .modelAlias == "sonnet" and .reps == 1
   and .baseSha == $bs and .changeSha == $cs and .basePromptHash == $bh and .changePromptHash == $ch
   and .basePromptHash != .changePromptHash and .models == ["claude-sonnet-5-5"]
   and .claudeVersion == "9.9.9-stub" and (.rulesFingerprint | test("^[0-9a-f]{64}$"))' "$F" >/dev/null \
  && pass "case A: both SHAs, both prompt hashes, model id, version and fingerprint" || fail "case A header: $(jq -c 'del(.tasks)' "$F")"
jq -e '[.. | strings | select(startswith("/") or contains("/Users/") or contains("/tmp/") or contains("/var/"))] | length == 0' "$F" >/dev/null \
  && pass "case A: no absolute path in the results file" || fail "case A: a path leaked into the results file"

# changeCoveredHash: the whole covered set's hash of the change tree (what a prediction record pins, D-09).
HASHER="$REPO_DIR/bench/lib/prompt-hash.sh"
COV_CHANGE="$(bash "$HASHER" --root "$SCRATCH/tree-change" | jq -r .promptHash)"
COV_BASE="$(bash "$HASHER" --root "$SCRATCH/tree-base" | jq -r .promptHash)"
[ -n "$COV_CHANGE" ] && [ "$(jq -r .changeCoveredHash "$F")" = "$COV_CHANGE" ] && [ "$COV_CHANGE" != "$COV_BASE" ] \
  && pass "covered hash: the file carries the change tree's hash, not the base tree's" || fail "covered hash: $(jq -r .changeCoveredHash "$F") vs $COV_CHANGE"
node "$REPO_DIR/bench/lib/results.js" check "$F" >/dev/null 2>&1 \
  && pass "covered hash: the results check accepts the file with the new field" || fail "covered hash: results check refused the file"

# Refusal: a change tree whose dispatch-task.sh lost its marker lines (edited in a copy) is refused before any cell.
cp -R "$SCRATCH/tree-change" "$SCRATCH/tree-bad"
grep -v 'prompt-text' "$SCRATCH/tree-bad/orchestration/lib/dispatch-task.sh" > "$SCRATCH/dt.tmp" \
  && mv "$SCRATCH/dt.tmp" "$SCRATCH/tree-bad/orchestration/lib/dispatch-task.sh"
bash "$RUN" --models sonnet --only change --deadline 60 --base "$SCRATCH/tree-base" --change "$SCRATCH/tree-bad" \
  --results "$RES/bad" --scratch "$SCR/bad" >/dev/null 2>"$SCRATCH/bad.err"
RC=$?
[ "$RC" -ne 0 ] && [ ! -e "$RES/bad" ] && [ ! -e "$SCR/bad" ] && [ -s "$SCRATCH/bad.err" ] \
  && pass "covered hash: a tree the hash script refuses stops the run before any cell, no results file" || fail "covered hash refusal: rc=$RC err=$(cat "$SCRATCH/bad.err")"

echo ""
echo "Passed: $PASS_COUNT  Failed: $FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
