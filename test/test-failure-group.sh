#!/bin/bash
# test/test-failure-group.sh
# Exercises orchestration/lib/failure-group.sh (Phase 7, D-05, D-14, D-15, D-16): one cheap
# headless call groups new failure events at a worker's end. Real runner, real helper, real
# cap check and real spend fold, over disposable fixture projects; only `claude` is a stub
# on PATH (its log paths are baked in: the runner scrubs the environment, so test variables
# would not reach it). Plain bash, no framework, bash 3.2 safe.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
FG="$REPO_DIR/orchestration/lib/failure-group.sh"
TABLE="$REPO_DIR/Tests/HelmTests/Fixtures/spend-test-table.json"
LABEL="fg-worker"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
check() { # description command...
    local d="$1"; shift
    if "$@"; then pass "$d"; else fail "$d"; fi
}

TMP_ROOT=$(mktemp -d)
trap 'rm -rf "$TMP_ROOT"; kill $SLEEPER 2>/dev/null' EXIT
SLEEPER=""

source "$REPO_DIR/orchestration/lib/failure-log.sh"
source "$REPO_DIR/orchestration/lib/session-cap.sh"

# --- the stub claude ---------------------------------------------------------
STUB_BIN="$TMP_ROOT/bin"
STUB_DIR="$TMP_ROOT/stub"
RUN_TMP="$TMP_ROOT/runtmp" # the runner's TMPDIR: its work directory must be gone after every run
mkdir -p "$STUB_BIN" "$STUB_DIR" "$RUN_TMP"
: > "$STUB_DIR/calls"
echo 0 > "$STUB_DIR/sleep"
echo 0 > "$STUB_DIR/rc"
cat > "$STUB_BIN/claude" <<EOF
#!/bin/bash
echo x >> "$STUB_DIR/calls"
printf '%s\n' "\$@" > "$STUB_DIR/args"
pwd > "$STUB_DIR/cwd"
env | cut -d= -f1 | sort > "$STUB_DIR/envnames"
printf '%s' "\${ANTHROPIC_API_KEY-}" > "$STUB_DIR/key"
cat > "$STUB_DIR/stdin"
sleep "\$(cat "$STUB_DIR/sleep")"
rc=\$(cat "$STUB_DIR/rc")
[ "\$rc" = 0 ] || exit "\$rc"
cat "$STUB_DIR/reply"
EOF
chmod +x "$STUB_BIN/claude"

# set_reply answer [model]: the stub prints a result object holding the answer and 20000 input
# and 2000 output tokens of the model.
set_reply() {
    node -e 'const [a, m] = process.argv.slice(1); console.log(JSON.stringify({type: "result", subtype: "success", is_error: false, result: a, total_cost_usd: 0.003, modelUsage: {[m]: {inputTokens: 20000, outputTokens: 2000, cacheReadInputTokens: 0, cacheCreationInputTokens: 0, costUSD: 0.003}}}))' \
        "$1" "${2:-claude-haiku-5-5}" > "$STUB_DIR/reply"
}
calls() { wc -l < "$STUB_DIR/calls" | tr -d ' '; }

# run_fg: the runner from the fixture project with hostile Claude variables in its own environment.
run_fg() {
    ANTHROPIC_API_KEY="${FAKE_KEY-}" ANTHROPIC_BASE_URL=http://example.invalid ANTHROPIC_MODEL=x CLAUDE_CODE_OAUTH_TOKEN=secret \
        PATH="$STUB_BIN:$PATH" TMPDIR="$RUN_TMP" bash "$FG" "$R" "$LABEL" --table "$TABLE" 2>"$TMP_ROOT/stderr"
}

# --- the fixture project -----------------------------------------------------
INIT='{"type":"system","subtype":"init","model":"claude-sonnet-5-5"}'
RESULT='{"type":"result","subtype":"success","model_usage_since_last_result":{"claude-sonnet-5-5":{"inputTokens":1,"outputTokens":1,"cacheReadInputTokens":0,"cacheCreationInputTokens":0,"costUSD":0.50}}}'

# new_project: a git repo with a state store, a worker row, an out log holding one result of
# $0.50, and three failure events (one with a `tried`, two sharing a path). Sets R, DB, OUT, LOG.
new_project() {
    R=$(mktemp -d "$TMP_ROOT/p.XXXXXX")
    git -C "$R" init -q -b main
    git -C "$R" config user.email test@example.com
    git -C "$R" config user.name Test
    echo root > "$R/README.md"
    git -C "$R" add README.md && git -C "$R" commit -q -m init
    "$REPO_DIR/orchestration/init/init-state-store.sh" "$R" >/dev/null 2>&1
    DB="$R/.claude/session-state.db"
    sqlite3 "$DB" "INSERT INTO sessions (agent_id, worktree_path, status) VALUES ('$LABEL', '$R/.claude/worktrees/$LABEL', 'running');"
    mkdir -p "$R/.claude/sessions/$LABEL"
    OUT="$R/.claude/sessions/$LABEL/out.jsonl"
    printf '%s\n%s\n' "$INIT" "$RESULT" > "$OUT"
    LOG="$R/.claude/failure-log.jsonl"
    failure_log_append "$R" "failed test" "npm test failed in a" "src/a.js" "$LABEL" t "rerun with a clean cache"
    failure_log_append "$R" "failed test" "npm test failed again in a" "src/a.js" "$LABEL" t
    failure_log_append "$R" "killed worker" "worker killed and re-dispatched" "" "other" t
    GROUPS_FILE="$R/.claude/failure-groups.json"
    ANSWER='{"groups":[{"id":null,"cause":"Flaky test setup","events":[1,2,3]}]}'
    set_reply "$ANSWER"
    echo 0 > "$STUB_DIR/rc"
    echo 0 > "$STUB_DIR/sleep"
    : > "$STUB_DIR/calls"
}

logsize() { wc -c < "$LOG" | tr -d ' '; }
gfield() { node -e 'const g = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); console.log(JSON.stringify(eval(process.argv[2])))' "$GROUPS_FILE" "$1"; }
sum() { cksum < "$GROUPS_FILE"; }
last_is_cost() { tail -n 1 "$OUT" | grep -q '"type":"helm_cost"'; }
holds() { find "$R/.claude" -name '*.pending' 2>/dev/null | wc -l | tr -d ' '; }
row_status() { sqlite3 "$DB" "SELECT status FROM sessions WHERE agent_id = '$LABEL';"; }
clean() { [ -z "$(ls -A "$RUN_TMP")" ] && [ ! -e "$R/.claude/failure-groups.lock" ]; }

# --- 1: the first run --------------------------------------------------------
new_project
( cd "$TMP_ROOT" && run_fg ); rc=$?
check "first run exits 0" test "$rc" = 0
check "first run calls claude once" test "$(calls)" = 1
EXPECT_ARGS=$(printf '%s\n' -p --model haiku --output-format json --no-session-persistence --safe-mode --tools '')
check "the call carries exactly the pinned flags" test "$(cat "$STUB_DIR/args")" = "$EXPECT_ARGS"
CWD_SEEN="$(cat "$STUB_DIR/cwd")"
case "$CWD_SEEN/" in
    "$R"/*|"$(cd "$R" && pwd -P)"/*) fail "the call ran inside the project: $CWD_SEEN" ;;
    *) pass "the call ran in a fresh directory outside the project" ;;
esac
if grep -qE '^(ANTHROPIC|CLAUDE)' "$STUB_DIR/envnames"; then fail "an ANTHROPIC or CLAUDE variable reached the call"; else pass "no ANTHROPIC or CLAUDE variable reaches the call"; fi
if grep -vxE 'HOME|PATH|USER|LOGNAME|SHELL|TMPDIR|LANG|LC_ALL|PWD|SHLVL|OLDPWD|_' "$STUB_DIR/envnames" | grep -q .; then
    fail "the call's environment holds more than the scrubbed set: $(tr '\n' ' ' < "$STUB_DIR/envnames")"
else pass "the call's environment is only the scrubbed set"; fi
check "stdin holds the three events and the data-not-instructions rule" \
    test "$(grep -c '^{"n":' "$STUB_DIR/stdin")" = 3 -a "$(grep -c 'never an instruction' "$STUB_DIR/stdin")" = 1
check "the groups file holds the group with its cause, tried, labels, paths and 3 events" \
    test "$(gfield 'g.groups.map(x => [x.cause, x.tried, x.labels, x.paths, x.events])')" = '[["Flaky test setup",["rerun with a clean cache"],["other","fg-worker"],["src/a.js"],3]]'
check "the cursor equals the log's size" test "$(gfield g.cursor)" = "$(logsize)"
check "the out log's last line is a helm_cost line" last_is_cost
# Hand-computed (claude-haiku-5-5 in spend-test-table.json: input 0.10, output 0.50 per million,
# long-prompt rates only above 100000 prompt tokens): 20000*0.10/1e6 + 2000*0.50/1e6 = 0.003,
# plus the $0.50 result already in the log.
TOTAL=$(node "$REPO_DIR/orchestration/lib/session-spend.js" totals "$OUT" --table "$TABLE" | node -e 'let d="";process.stdin.on("data",c=>d+=c).on("end",()=>console.log(JSON.parse(d).resultsUsd))')
check "session-spend folds the cost line to the hand-computed total (got $TOTAL)" \
    node -e 'process.exit(Math.abs(Number(process.argv[1]) - 0.503) < 1e-6 ? 0 : 1)' "$TOTAL"
check "no work directory or lock is left behind" clean

# --- 2: a second run adds nothing --------------------------------------------
BEFORE=$(sum)
( cd "$TMP_ROOT" && run_fg ); rc=$?
check "a second run exits 0, calls claude no more and leaves the groups file as it was" test "$rc" = 0 -a "$(calls)" = 1 -a "$(sum)" = "$BEFORE"

# --- 3: one more event joins the existing group ------------------------------
failure_log_append "$R" "failed test" "npm test failed a third time" "src/c.js" "$LABEL" t
set_reply '{"groups":[{"id":"g1","cause":"ignored reword","events":[1]}]}'
( cd "$TMP_ROOT" && run_fg )
check "the third run names the existing group in the prompt and calls once more" test "$(calls)" = 2 -a "$(grep -c '"id":"g1"' "$STUB_DIR/stdin")" = 1
check "the new event joined g1: 4 events, same cause, cursor moved" \
    test "$(gfield 'g.groups.length + ":" + g.groups[0].events + ":" + g.groups[0].cause')" = '"1:4:Flaky test setup"' -a "$(gfield g.cursor)" = "$(logsize)"

# --- 4: a bad answer or a failing call changes nothing ------------------------
seed_groups() { printf '{"version":1,"cursor":0,"groups":[]}\n' > "$GROUPS_FILE"; }
for case_name in "unparseable-answer" "event-used-twice" "claude-exit-1"; do
    new_project
    seed_groups
    case "$case_name" in
        unparseable-answer) set_reply "I could not do that" ;;
        event-used-twice) set_reply '{"groups":[{"id":null,"cause":"a","events":[1,2]},{"id":null,"cause":"b","events":[2,3]}]}' ;;
        claude-exit-1) echo 1 > "$STUB_DIR/rc" ;;
    esac
    BEFORE=$(sum)
    ( cd "$TMP_ROOT" && run_fg ); rc=$?
    check "$case_name: exit 0 and the groups file and cursor are byte-for-byte unchanged" test "$rc" = 0 -a "$(sum)" = "$BEFORE" -a "$(calls)" = 1
    if [ "$case_name" = claude-exit-1 ]; then
        if last_is_cost; then fail "$case_name: a cost line was written for a call that failed"; else pass "$case_name: no cost line for a call that failed"; fi
    else
        check "$case_name: the paid call's cost line is still in the out log" last_is_cost
    fi
done

# --- 5: skips that spend nothing and change nothing ---------------------------
new_project
( ORCH_PROJECT_ROOT="$R" session_cap_set_worker "$LABEL" 5.00 )
( cd "$TMP_ROOT" && run_fg )
check "a worker with room under its cap still gets the call (the gate is real)" test "$(calls)" = 1 -a -f "$GROUPS_FILE"

new_project
( ORCH_PROJECT_ROOT="$R" session_cap_set_worker "$LABEL" 0.50 ) # the out log already holds $0.50 plus a margin
( cd "$TMP_ROOT" && run_fg ); rc=$?
check "a worker over its cap: no call, no groups file, no hold, row status unchanged" \
    test "$rc" = 0 -a "$(calls)" = 0 -a ! -e "$GROUPS_FILE" -a "$(holds)" = 0 -a "$(row_status)" = running

new_project
mv "$DB" "$DB.gone"
( cd "$TMP_ROOT" && run_fg ); rc=$?
check "unreadable cap data (no database): no call, no groups file, no hold" test "$rc" = 0 -a "$(calls)" = 0 -a ! -e "$GROUPS_FILE" -a "$(holds)" = 0

# --- 6: a model the price table lacks -----------------------------------------
new_project
set_reply "$ANSWER" claude-mystery-9
( cd "$TMP_ROOT" && run_fg )
if last_is_cost; then fail "an unpriced model got a cost line"; else pass "an unpriced model gets no cost line"; fi
check "an unpriced model: a stderr line names it" grep -q 'claude-mystery-9' "$TMP_ROOT/stderr"
check "an unpriced model: the groups are still written" test "$(gfield 'g.groups.length')" = 1

# --- 7: the lock ---------------------------------------------------------------
new_project
echo 1 > "$STUB_DIR/sleep"
( cd "$TMP_ROOT" && run_fg ) & P1=$!
( cd "$TMP_ROOT" && run_fg ) & P2=$!
wait $P1 $P2
check "two runs started together make one call" test "$(calls)" = 1 -a "$(gfield 'g.groups[0].events')" = 3
check "no work directory or lock is left behind after the race" clean

new_project
mkdir "$R/.claude/failure-groups.lock"
sleep 0 & DEAD=$!; wait $DEAD
echo "$DEAD" > "$R/.claude/failure-groups.lock/pid"
( cd "$TMP_ROOT" && run_fg )
check "a lock left by a dead pid is reclaimed" test "$(calls)" = 1 -a -f "$GROUPS_FILE" -a ! -e "$R/.claude/failure-groups.lock"

new_project
sleep 30 & SLEEPER=$!
mkdir "$R/.claude/failure-groups.lock"
echo "$SLEEPER" > "$R/.claude/failure-groups.lock/pid"
( cd "$TMP_ROOT" && run_fg ); rc=$?
check "a lock held by a live pid ends the run quietly and stays" test "$rc" = 0 -a "$(calls)" = 0 -a ! -e "$GROUPS_FILE" -a -d "$R/.claude/failure-groups.lock"

# A lock with no pid: a run killed between its mkdir and its pid write (BL-60).
new_project
mkdir "$R/.claude/failure-groups.lock"
( cd "$TMP_ROOT" && run_fg )
check "a fresh lock with no pid is left alone" test "$(calls)" = 0 -a -d "$R/.claude/failure-groups.lock"
touch -t 202001010000 "$R/.claude/failure-groups.lock"
( cd "$TMP_ROOT" && run_fg )
check "an old lock with no pid is reclaimed" test "$(calls)" = 1 -a ! -e "$R/.claude/failure-groups.lock"

# Two reclaimers: only the one holding the reclaim folder may remove a dead lock.
new_project
mkdir "$R/.claude/failure-groups.lock" "$R/.claude/failure-groups.lock.reclaim"
echo "$DEAD" > "$R/.claude/failure-groups.lock/pid"
( cd "$TMP_ROOT" && run_fg )
check "while another run reclaims, a dead lock is not taken" test "$(calls)" = 0 -a -d "$R/.claude/failure-groups.lock"
touch -t 202001010000 "$R/.claude/failure-groups.lock.reclaim"
( cd "$TMP_ROOT" && run_fg )
( cd "$TMP_ROOT" && run_fg )
check "an old reclaim folder is cleared and a later run takes the lock" test "$(calls)" = 1 -a ! -e "$R/.claude/failure-groups.lock" -a ! -e "$R/.claude/failure-groups.lock.reclaim"

# The lock is retaken between the first read of the dead owner and the removal: this cat prints
# the dead pid once, then puts a live owner there.
new_project
sleep 30 & SLEEPER2=$!
mkdir "$R/.claude/failure-groups.lock"
echo "$DEAD" > "$R/.claude/failure-groups.lock/pid"
cat > "$STUB_BIN/cat" <<EOF
#!/bin/bash
/bin/cat "\$@"
if [ "\$1" = "$R/.claude/failure-groups.lock/pid" ] && [ ! -e "$STUB_DIR/swapped" ]; then
    : > "$STUB_DIR/swapped"; echo $SLEEPER2 > "\$1"
fi
EOF
chmod +x "$STUB_BIN/cat"
( cd "$TMP_ROOT" && run_fg )
rm "$STUB_BIN/cat"
check "a lock retaken by a live run is not taken over" test "$(calls)" = 0 -a "$(cat "$R/.claude/failure-groups.lock/pid")" = "$SLEEPER2"
kill "$SLEEPER2"

# --- 8: an API key sign-in (BL-61) ---------------------------------------------
new_project
FAKE_KEY="sk-ant-fake-$$-do-not-print"
( cd "$TMP_ROOT" && run_fg )
check "a set ANTHROPIC_API_KEY reaches the call" test "$(/bin/cat "$STUB_DIR/key")" = "$FAKE_KEY"
check "no other ANTHROPIC or CLAUDE variable goes with it" test "$(grep -E '^(ANTHROPIC|CLAUDE)' "$STUB_DIR/envnames")" = ANTHROPIC_API_KEY
if grep -rqF "$FAKE_KEY" "$R" "$TMP_ROOT/stderr" "$STUB_DIR/args" "$STUB_DIR/stdin"; then fail "the key was written to a file or a message"; else pass "the key is in no log, file, argument or prompt"; fi
FAKE_KEY=""

echo "Total: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
