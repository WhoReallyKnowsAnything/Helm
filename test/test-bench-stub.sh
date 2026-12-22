#!/bin/bash
# test/test-bench-stub.sh
# The stub `claude` (test/fixtures/bench-stub-claude.sh) keeps the contract the
# other bench tests rely on: `update` and `--version`, and as a worker the events
# it writes and the reference solution it applies.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
STUB="$SCRIPT_DIR/fixtures/bench-stub-claude.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

SCRATCH="$(mktemp -d /tmp/bstub.XXXXXX)"
trap 'rm -rf "$SCRATCH"' EXIT

OUT="$(bash "$STUB" update 2>&1)"; RC=$?
[ "$RC" = 0 ] && [ -z "$OUT" ] && pass "update exits 0 with no output" || fail "update: rc=$RC out=$OUT"

[ "$(bash "$STUB" --version)" = "9.9.9-stub (Claude Code)" ] && pass "--version prints the stub line" || fail "--version line differs"

TASK="$REPO_DIR/bench/tasks/off-by-one"
bash "$REPO_DIR/bench/lib/fixture.sh" "$TASK" "$SCRATCH/wt" >/dev/null || fail "fixture build"
# shellcheck source=/dev/null
source "$REPO_DIR/orchestration/lib/stream-json.sh"
mkdir -p "$SCRATCH/args"
LOG="$SCRATCH/out.jsonl"
stream_json_user_line "$(cat "$TASK/task.txt")" \
  | (cd "$SCRATCH/wt" && STUB_NO_DONE=1 STUB_TASKS_DIR="$REPO_DIR/bench/tasks" STUB_ARGS_DIR="$SCRATCH/args" \
      bash "$STUB" -p --name bench-x --model sonnet) > "$LOG"

jq -es '.[0].type == "system" and .[0].subtype == "init" and .[0].claude_code_version == "9.9.9-stub"
        and .[1].type == "result" and .[1].total_cost_usd == 0.02
        and (.[1].modelUsage | keys) == ["claude-sonnet-5-5"]
        and (.[1].model_usage_since_last_result | keys) == ["claude-sonnet-5-5"]' "$LOG" >/dev/null \
  && pass "worker writes an init event, then a result event with cost and modelUsage" \
  || fail "worker events: $(cat "$LOG")"

grep -qx -- '--launch--' "$SCRATCH/args/bench-x" && grep -qx -- '--model' "$SCRATCH/args/bench-x" \
  && pass "worker logs its launch arguments under the label" || fail "no argument log"

SCORE="$(node "$REPO_DIR/bench/lib/score.js" "$SCRATCH/wt" "$TASK")"
echo "$SCORE" | jq -e '.total > 0 and .passed == .total' >/dev/null \
  && pass "reference applied: scorer passes every test" || fail "score after the stub: $SCORE"

echo ""
echo "Passed: $PASS_COUNT  Failed: $FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
