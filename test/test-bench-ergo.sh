#!/bin/bash
# test/test-bench-ergo.sh
# Ergo workers run only when the tree's own ergo_dispatch_check passes. Not set up:
# one `ergo not set up, skipped` line, exit 0, and the Opus and Sonnet passes are
# unaffected (AC5). Set up: the Ergo pass goes through the same path (BENCH-04).
# The proxy is never reached or started: the health check is pointed at a closed
# port (not set up) or at a file:// URL (the check only needs a successful fetch).

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
RUN="$REPO_DIR/bench/run.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

# Test environment (built before the first tmux call).
SCRATCH="$(mktemp -d /tmp/bergo.XXXXXX)"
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

# An Ergo that is set up: a settings file naming the model, and a health URL that fetches.
mkdir -p "$SCRATCH/ergo"
printf '{"env":{"ANTHROPIC_MODEL":"global.amazon.ergo-1.0"}}\n' > "$SCRATCH/ergo/claude-settings.json"
printf 'ok\n' > "$SCRATCH/health.txt"
GOOD_URL="file://$SCRATCH/health.txt"

run() { # name results-dir args...: runs the bench, output in $SCRATCH/<name>.out
  local name="$1" res="$2"; shift 2
  bash "$RUN" --tasks off-by-one --only change --deadline 60 --base "$SCRATCH/tree-base" --change "$SCRATCH/tree-change" \
    --results "$res" --scratch "$SCRATCH/scratch-$name" "$@" >"$SCRATCH/$name.out" 2>&1
}
skip_lines() { grep -c '^ergo not set up, skipped$' "$SCRATCH/$1.out"; }
ok_file() { jq -e '.aggregate.total > 0 and .aggregate.passed == .aggregate.total' "$1" >/dev/null 2>&1; }

# (a) the proxy does not answer: Ergo skipped once, the other two passes done
ERGO_DIR="$SCRATCH/ergo" ERGO_HEALTH_URL="http://127.0.0.1:1/" run a "$SCRATCH/res-a" --models opus,sonnet,ergo
RC=$?
K="$(find "$SCRATCH/res-a" -mindepth 1 -maxdepth 1 -type d | head -1)"
[ "$RC" = 0 ] && [ "$(skip_lines a)" = 1 ] && ok_file "$K/opus-change.json" && ok_file "$K/sonnet-change.json" \
  && [ -z "$(find "$SCRATCH/res-a" -name 'ergo-*')" ] \
  && pass "(a) proxy down: one skip line, exit 0, opus and sonnet passes unaffected, no ergo file" \
  || { fail "(a) rc=$RC skips=$(skip_lines a) files=$(find "$SCRATCH/res-a" -type f)"; tail -8 "$SCRATCH/a.out" | sed 's/^/    | /'; }

# (c) set up: the Ergo pass runs through the same path and records the id the log shows
ERGO_DIR="$SCRATCH/ergo" ERGO_HEALTH_URL="$GOOD_URL" run c "$SCRATCH/res-c" --models ergo
RC=$?
K="$(find "$SCRATCH/res-c" -mindepth 1 -maxdepth 1 -type d | head -1)"
F="$K/ergo-change.json"
[ "$RC" = 0 ] && [ "$(skip_lines c)" = 0 ] && ok_file "$F" \
  && jq -e '.modelAlias == "ergo" and .models == ["global.amazon.ergo-1.0"]' "$F" >/dev/null \
  && pass "(c) set up: ergo-change.json, modelAlias ergo, the exact model id from the log, full score" \
  || { fail "(c) rc=$RC skips=$(skip_lines c) files=$(find "$SCRATCH/res-c" -type f)"; tail -8 "$SCRATCH/c.out" | sed 's/^/    | /'; }

# (b) the same set-up Ergo, but the change tree has no ergo-route.sh: not set up
rm -f "$SCRATCH/tree-change/orchestration/lib/ergo-route.sh"
ERGO_DIR="$SCRATCH/ergo" ERGO_HEALTH_URL="$GOOD_URL" run b "$SCRATCH/res-b" --models opus,sonnet,ergo
RC=$?
K="$(find "$SCRATCH/res-b" -mindepth 1 -maxdepth 1 -type d | head -1)"
[ "$RC" = 0 ] && [ "$(skip_lines b)" = 1 ] && ok_file "$K/opus-change.json" && ok_file "$K/sonnet-change.json" \
  && [ -z "$(find "$SCRATCH/res-b" -name 'ergo-*')" ] \
  && pass "(b) ergo-route.sh deleted from the tree: one skip line, exit 0, no other edit needed" \
  || { fail "(b) rc=$RC skips=$(skip_lines b) files=$(find "$SCRATCH/res-b" -type f)"; tail -8 "$SCRATCH/b.out" | sed 's/^/    | /'; }

echo ""
echo "Passed: $PASS_COUNT  Failed: $FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
