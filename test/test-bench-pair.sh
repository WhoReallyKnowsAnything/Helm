#!/bin/bash
# test/test-bench-pair.sh
# Case B: a pair. bench/run.sh runs both variants of one model over a task with two
# reps, writes one results file per variant under one key, and launches each
# variant's workers through its OWN tree (BENCH-02): the stub logs the arguments of
# every launch, including the --append-system-prompt-file path dispatch built.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
RUN="$REPO_DIR/bench/run.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

# Test environment (built before the first tmux call).
SCRATCH="$(mktemp -d /tmp/bpair.XXXXXX)"
trap 'rm -rf "$SCRATCH"' EXIT
mkdir -p "$SCRATCH/home" "$SCRATCH/tmp" "$SCRATCH/tmx" "$SCRATCH/bin" "$SCRATCH/args"
export HOME="$SCRATCH/home" TMPDIR="$SCRATCH/tmp" TMUX_TMPDIR="$SCRATCH/tmx"
unset TMUX
cp "$SCRIPT_DIR/fixtures/bench-stub-claude.sh" "$SCRATCH/bin/claude"
printf '#!/bin/bash\nexit 0\n' > "$SCRATCH/bin/lean-ctx"
chmod +x "$SCRATCH/bin/claude" "$SCRATCH/bin/lean-ctx"
export PATH="$SCRATCH/bin:$PATH"
export STUB_TASKS_DIR="$REPO_DIR/bench/tasks" STUB_ARGS_DIR="$SCRATCH/args"
export DISPATCH_READY_TIMEOUT=0 BENCH_LIVE=1

# Two throwaway Helm trees; the second has one line more in its worker prompt.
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
BASE_REAL="$(cd "$SCRATCH/tree-base" && pwd -P)"
CHANGE_REAL="$(cd "$SCRATCH/tree-change" && pwd -P)"

RES="$SCRATCH/results"
bash "$RUN" --models sonnet --tasks off-by-one --reps 2 --deadline 60 --base "$SCRATCH/tree-base" --change "$SCRATCH/tree-change" \
  --results "$RES" --scratch "$SCRATCH/scratch" >"$SCRATCH/b.out" 2>"$SCRATCH/b.err"
RC=$?
KEYDIR="$(find "$RES" -mindepth 1 -maxdepth 1 -type d | head -1)"
FB="$KEYDIR/sonnet-base.json"
FC="$KEYDIR/sonnet-change.json"
[ "$RC" = 0 ] && [ "$(find "$RES" -type f | wc -l | tr -d ' ')" = 2 ] && [ -f "$FB" ] && [ -f "$FC" ] \
  && pass "case B: sonnet-base.json and sonnet-change.json, in one key folder" \
  || { fail "case B: rc=$RC files=$(find "$RES" -type f)"; sed 's/^/    | /' "$SCRATCH/b.err" | tail -15; }

jq -e '(.tasks | length) == 2 and .reps == 2 and ([.tasks[].rep] == [1, 2]) and all(.tasks[]; .passed == .total and .total > 0)' "$FB" >/dev/null \
  && jq -e '(.tasks | length) == 2 and .reps == 2 and ([.tasks[].rep] == [1, 2]) and all(.tasks[]; .passed == .total and .total > 0)' "$FC" >/dev/null \
  && pass "case B: each file holds two records (reps 2)" || fail "case B records"
[ "$(jq -c '[.baseSha, .changeSha, .basePromptHash, .changePromptHash]' "$FB")" = "$(jq -c '[.baseSha, .changeSha, .basePromptHash, .changePromptHash]' "$FC")" ] \
  && [ "$(jq -r '.variant' "$FB")" = base ] && [ "$(jq -r '.variant' "$FC")" = change ] \
  && [ "$(jq -r '.baseSha' "$FB")" = "$(git -C "$SCRATCH/tree-base" rev-parse HEAD)" ] \
  && [ "$(jq -r '.changeSha' "$FB")" = "$(git -C "$SCRATCH/tree-change" rev-parse HEAD)" ] \
  && pass "case B: both files carry the same two SHAs and hashes" || fail "case B keys differ between the files"

# One launch block per cell, in run order: base, base, change, change.
PROMPTS="$(awk '/^--append-system-prompt-file$/ { getline; print }' "$SCRATCH/args/bench-off-by-one")"
[ "$(echo "$PROMPTS" | wc -l | tr -d ' ')" = 4 ] \
  && [ "$(echo "$PROMPTS" | sed -n '1,2p' | grep -c "^$BASE_REAL/orchestration/prompts/")" = 2 ] \
  && [ "$(echo "$PROMPTS" | sed -n '3,4p' | grep -c "^$CHANGE_REAL/orchestration/prompts/")" = 2 ] \
  && pass "case B: base workers launched with the base tree's prompt file, change workers with the change tree's" \
  || fail "case B launch prompt files: $PROMPTS"

echo ""
echo "Passed: $PASS_COUNT  Failed: $FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
