#!/bin/bash
# test/test-mark-done-grouping.sh
# dispatch-task.sh --mark-done starts the failure grouping (Phase 7, D-14, D-05): only for a
# non-empty failure log, detached, ending in the groups file, and never changing --mark-done's own
# exit status or output. Real dispatch-task.sh and real runner over a disposable fixture repo with a
# state store and a worker row; only `claude` (sleeps 2 seconds, counts its calls, paths baked in
# because the runner scrubs the environment) and tmux are stubs on PATH. Plain bash, bash 3.2 safe.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DISPATCH="$REPO_DIR/orchestration/lib/dispatch-task.sh"
LABEL="md-worker"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

TMP_ROOT=$(mktemp -d)
trap 'rm -rf "$TMP_ROOT"' EXIT

source "$REPO_DIR/orchestration/lib/failure-log.sh"

STUB_BIN="$TMP_ROOT/bin"
mkdir -p "$STUB_BIN"
CALLS="$TMP_ROOT/calls"
: > "$CALLS"
printf '#!/bin/bash\nexit 0\n' > "$STUB_BIN/tmux"
cat > "$STUB_BIN/claude" <<EOF
#!/bin/bash
echo x >> "$CALLS"
cat > /dev/null
sleep 2
cat "$TMP_ROOT/reply"
EOF
chmod +x "$STUB_BIN/tmux" "$STUB_BIN/claude"
node -e 'console.log(JSON.stringify({type: "result", subtype: "success", is_error: false, result: JSON.stringify({groups: [{id: null, cause: "Flaky setup", events: [1, 2]}]}), total_cost_usd: 0.003, modelUsage: {"claude-haiku-5-5": {inputTokens: 2000, outputTokens: 200, cacheReadInputTokens: 0, cacheCreationInputTokens: 0, costUSD: 0.003}}}))' > "$TMP_ROOT/reply"

calls() { wc -l < "$CALLS" | tr -d ' '; }
now_ms() { perl -MTime::HiRes=time -e 'printf "%d", time * 1000'; }

# new_project: a repo with a state store, a linked worktree and a live worker row for it, and an
# out log. Sets R (project), WT (worker worktree), DB, GROUPS_FILE, LOG.
new_project() {
    R=$(mktemp -d "$TMP_ROOT/p.XXXXXX")
    git -C "$R" init -q -b main
    git -C "$R" config user.email test@example.com
    git -C "$R" config user.name Test
    echo root > "$R/README.md"
    git -C "$R" add README.md && git -C "$R" commit -q -m init
    "$REPO_DIR/orchestration/init/init-state-store.sh" "$R" >/dev/null 2>&1
    git -C "$R" worktree add -q -b "br-$LABEL" "$R/.claude/worktrees/$LABEL"
    WT=$(git -C "$R/.claude/worktrees/$LABEL" rev-parse --show-toplevel)
    DB="$R/.claude/session-state.db"
    sqlite3 "$DB" "INSERT INTO sessions (agent_id, worktree_path, status) VALUES ('$LABEL', '$WT', 'running');"
    mkdir -p "$R/.claude/sessions/$LABEL"
    printf '%s\n' '{"type":"system","subtype":"init","model":"claude-sonnet-5-5"}' > "$R/.claude/sessions/$LABEL/out.jsonl"
    LOG="$R/.claude/failure-log.jsonl"
    GROUPS_FILE="$R/.claude/failure-groups.json"
}
add_events() {
    failure_log_append "$R" "failed test" "npm test failed in a" "src/a.js" "$LABEL" t "rerun with a clean cache"
    failure_log_append "$R" "failed test" "npm test failed again in a" "src/a.js" "$LABEL" t
}

# mark_done [dispatch script]: --mark-done from the worker's worktree; sets MD_OUT (stdout and stderr
# together), MD_RC and MD_MS (how long the command took).
mark_done() {
    local script="${1:-$DISPATCH}" t0
    t0=$(now_ms)
    MD_OUT=$(cd "$WT" && ORCH_PROJECT_ROOT="$R" PATH="$STUB_BIN:$PATH" bash "$script" --mark-done "$LABEL" "all done" 2>&1)
    MD_RC=$?
    MD_MS=$(( $(now_ms) - t0 ))
}
last_event() { sqlite3 "$DB" "SELECT last_event FROM sessions WHERE agent_id='$LABEL';"; }
# wait_for_end: the groups file exists and the runner has released its lock, within 20 seconds.
wait_for_end() {
    local i
    for i in $(seq 1 100); do
        [ -s "$GROUPS_FILE" ] && [ ! -e "$R/.claude/failure-groups.lock" ] && return 0
        sleep 0.2
    done
    return 1
}

# --- 1: no log and an empty log start nothing -------------------------------
new_project
mark_done
NO_LOG_OUT="$MD_OUT"; NO_LOG_RC=$MD_RC
: > "$LOG"
mark_done
sleep 4
if [ "$NO_LOG_RC" -eq 0 ] && [ "$MD_RC" -eq 0 ] && [ "$(last_event)" = "done" ] \
    && [ "$(calls)" = "0" ] && [ ! -e "$GROUPS_FILE" ]; then
    pass "no failure log and an empty one: done recorded, claude never called, no groups file"
else
    fail "no log / empty log (rc=$NO_LOG_RC/$MD_RC event=$(last_event) calls=$(calls) groups=$([ -e "$GROUPS_FILE" ] && echo yes || echo no))"
fi

# --- 2: a log of two events starts the run, detached ------------------------
new_project
add_events
LOG_SIZE=$(wc -c < "$LOG" | tr -d ' ')
mark_done
if [ "$MD_RC" -eq 0 ] && [ "$MD_OUT" = "$NO_LOG_OUT" ]; then
    pass "with a log, --mark-done keeps its exit status and its output"
else
    fail "with a log: rc=$MD_RC out=[$MD_OUT] against [$NO_LOG_OUT]"
fi
if [ "$MD_MS" -lt 1800 ] && [ ! -e "$GROUPS_FILE" ]; then
    pass "--mark-done returned in ${MD_MS} ms, before the 2 second call ended (detached)"
else
    fail "--mark-done took ${MD_MS} ms or the groups file was already there"
fi
if [ "$(last_event)" = "done" ]; then
    pass "the row's event is done"
else
    fail "row event: $(last_event)"
fi
if wait_for_end; then
    pass "the groups file appears within the poll"
else
    fail "no groups file after 20 seconds"
fi
CURSOR=$(node -e 'const g = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); console.log(g.cursor + "|" + g.groups.length + "|" + g.groups[0].events)' "$GROUPS_FILE" 2>/dev/null)
if [ "$CURSOR" = "$LOG_SIZE|1|2" ] && [ "$(calls)" = "1" ]; then
    pass "the cursor is at the log's size, one group of 2 events, claude called once"
else
    fail "groups file: $CURSOR (log size $LOG_SIZE, calls $(calls))"
fi

# --- 3: a runner that cannot start leaves --mark-done as it was --------------
new_project
add_events
COPY="$TMP_ROOT/copy"
mkdir -p "$COPY"
cp -R "$REPO_DIR/orchestration" "$COPY/orchestration"
chmod 000 "$COPY/orchestration/lib/failure-group.sh"
BEFORE=$(calls)
mark_done "$COPY/orchestration/lib/dispatch-task.sh"
sleep 1
chmod 644 "$COPY/orchestration/lib/failure-group.sh"
if [ "$MD_RC" -eq 0 ] && [ "$MD_OUT" = "$NO_LOG_OUT" ] && [ "$(last_event)" = "done" ] \
    && [ "$(calls)" = "$BEFORE" ] && [ ! -e "$GROUPS_FILE" ]; then
    pass "an unreadable runner: exit status and output unchanged, done recorded, nothing grouped"
else
    fail "unreadable runner: rc=$MD_RC out=[$MD_OUT] event=$(last_event)"
fi

echo "$PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
