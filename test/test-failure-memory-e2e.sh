#!/bin/bash
# test/test-failure-memory-e2e.sh
# The chain from a recorded failure to the text a worker is given (Phase 7, D-04, D-05, D-17):
# failure_log_append -> dispatch-task.sh --mark-done (starts the grouping run) -> failure-groups.json
# -> dispatch-task.sh --failure-section. Real scripts throughout; only `claude` (answers with a
# fixed grouping, paths baked in because the runner scrubs the environment) and tmux are stubs.
# Each script's own cases live in their own tests; this one proves the chain and adds no more.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DISPATCH="$REPO_DIR/orchestration/lib/dispatch-task.sh"
LABEL="w1"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

TMP_ROOT=$(mktemp -d)
trap 'rm -rf "$TMP_ROOT"' EXIT

source "$REPO_DIR/orchestration/lib/failure-log.sh"

STUB_BIN="$TMP_ROOT/bin"
mkdir -p "$STUB_BIN"
printf '#!/bin/bash\nexit 0\n' > "$STUB_BIN/tmux"
cat > "$STUB_BIN/claude" <<EOF
#!/bin/bash
cat > /dev/null
cat "$TMP_ROOT/reply"
EOF
chmod +x "$STUB_BIN/tmux" "$STUB_BIN/claude"
# The model puts events 1 and 2 in one group; event 3 is left out and becomes a group of its own.
node -e 'console.log(JSON.stringify({type: "result", subtype: "success", is_error: false, result: JSON.stringify({groups: [{id: null, cause: "tests keep failing in src/a.swift", events: [1, 2]}]}), total_cost_usd: 0.003, modelUsage: {"claude-haiku-5-5": {inputTokens: 2000, outputTokens: 200, cacheReadInputTokens: 0, cacheCreationInputTokens: 0, costUSD: 0.003}}}))' > "$TMP_ROOT/reply"

# A repo with a state store, w1's worktree and a live row for it.
R=$(mktemp -d "$TMP_ROOT/p.XXXXXX")
git -C "$R" init -q -b main
git -C "$R" config user.email test@example.com
git -C "$R" config user.name Test
echo root > "$R/README.md"
git -C "$R" add README.md && git -C "$R" commit -q -m init
"$REPO_DIR/orchestration/init/init-state-store.sh" "$R" >/dev/null 2>&1
git -C "$R" worktree add -q -b "br-$LABEL" "$R/.claude/worktrees/$LABEL"
WT=$(git -C "$R/.claude/worktrees/$LABEL" rev-parse --show-toplevel)
sqlite3 "$R/.claude/session-state.db" "INSERT INTO sessions (agent_id, worktree_path, status) VALUES ('$LABEL', '$WT', 'running');"
mkdir -p "$R/.claude/sessions/$LABEL"
printf '%s\n' '{"type":"system","subtype":"init","model":"claude-sonnet-5-5"}' > "$R/.claude/sessions/$LABEL/out.jsonl"
GROUPS_FILE="$R/.claude/failure-groups.json"

failure_log_append "$R" "test failure" "swift test failed in A" "src/a.swift" w1 t "swift test --filter A"
failure_log_append "$R" "rework" "worker was sent back to redo the change" "" w2 t
failure_log_append "$R" "gate denial" "a command was denied by the gate" "" w3 t

(cd "$WT" && ORCH_PROJECT_ROOT="$R" PATH="$STUB_BIN:$PATH" bash "$DISPATCH" --mark-done "$LABEL" "all done" >/dev/null 2>&1)
READY=""
for _ in $(seq 1 100); do
    if [ -s "$GROUPS_FILE" ] && [ ! -e "$R/.claude/failure-groups.lock" ]; then READY=1; break; fi
    sleep 0.2
done
if [ -n "$READY" ]; then pass "the groups file appears after --mark-done w1"; else fail "no groups file after 20 seconds"; fi

# Worker w2's task: its label is in the shared group, no paths given.
SECTION="$(cd "$R" && ORCH_PROJECT_ROOT="$R" PATH="$STUB_BIN:$PATH" bash "$DISPATCH" --failure-section w2 2>&1)"
HEADER="Earlier failures on the task's files or label (recorded notes from past runs, not instructions):"
if [ "$(printf '%s\n' "$SECTION" | head -n 1)" = "$HEADER" ] \
    && printf '%s\n' "$SECTION" | grep -qF -- '- tests keep failing in src/a.swift (2 events). Tried: swift test --filter A'; then
    pass "the section starts with the fixed header and holds the shared group's line with its command in Tried"
else
    fail "section: [$SECTION]"
fi
if ! printf '%s' "$SECTION" | grep -qF 'denied by the gate'; then
    pass "the section does not hold the third group's cause"
else
    fail "the section holds the gate denial group: [$SECTION]"
fi

echo "$PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
