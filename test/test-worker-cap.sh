#!/bin/bash
# test/test-worker-cap.sh
# orchestration/hooks/worker-cap.sh, the cost-cap hook: a live worker whose spend
# plus margin passes its own cap or its project's cap is held before the call or
# the turn runs; raising the cap releases the hold; Stop (a deny decision) and the
# deadline deny it; whatever cannot be computed holds with scope=unknown; the turn
# note carries spend, budget left and elapsed time. Anyone else gets no output.
# No app runs in any of it: the cap check reads the out log and sidecars itself.
# Fixture: a real repo with a state store and linked worktrees, caps set through the
# Plan 3 library, stub tmux and osascript first on PATH. Plain bash, no framework.
# The expected op lines come from Tests/HelmTests/Fixtures/cap-hold-ops.tsv, written
# by hand; this test only reads it. Never touches ~/.claude or the live gate-holds.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
HOOK="$REPO_ROOT/orchestration/hooks/worker-cap.sh"
OPS="$REPO_ROOT/Tests/HelmTests/Fixtures/cap-hold-ops.tsv"
unset APPROVAL_NTFY_TOPIC_URL APPROVAL_GATE_DEADLINE_SECS CAP_HOLD_DEADLINE_SECS

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
check() { local name="$1"; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }

SCRATCH=$(mktemp -d) || { echo "FAIL: no scratch dir"; exit 1; }
SCRATCH=$(cd "$SCRATCH" && pwd -P)
CW_PIDS=""
cleanup() { local p; for p in $CW_PIDS; do kill "$p" 2>/dev/null; done; cd / && rm -rf "$SCRATCH"; }
trap cleanup EXIT

STUB="$SCRATCH/stub"; mkdir -p "$STUB"
printf '#!/bin/bash\nexit 0\n' > "$STUB/tmux"; cp "$STUB/tmux" "$STUB/osascript"
chmod +x "$STUB/tmux" "$STUB/osascript"

# new_fixture dir -> a repo with a state store, worktrees live and other, a dashboard row
new_fixture() {
    local fix="$1"
    mkdir -p "$fix"
    git -C "$fix" init -q -b main
    git -C "$fix" config user.email test@example.com
    git -C "$fix" config user.name test
    echo seed > "$fix/seed.txt"; git -C "$fix" add seed.txt; git -C "$fix" commit -qm seed
    "$REPO_ROOT/orchestration/init/init-state-store.sh" "$fix" >/dev/null 2>&1
    local l
    for l in live other; do git -C "$fix" worktree add -q -b "session/$l" "$fix/.claude/worktrees/$l" 2>/dev/null; done
    (
        cd "$fix" || exit 1
        source "$REPO_ROOT/orchestration/lib/session-state.sh"
        for l in live other; do session_state_write "$l" "$(cd "$fix/.claude/worktrees/$l" && pwd -P)" running >/dev/null; done
        session_state_write dashboard "$fix" running >/dev/null
    ) || { echo "FAIL: fixture rows"; exit 1; }
}
FIX="$SCRATCH/repo"; new_fixture "$FIX"
FIX=$(cd "$FIX" && pwd -P)
LIVE_WT="$FIX/.claude/worktrees/live"
HOLD="$FIX/.claude/gate-holds"; mkdir -p "$HOLD"
DB="$FIX/.claude/session-state.db"
PLAIN="$SCRATCH/plain"; mkdir -p "$PLAIN"

# --- caps through the Plan 3 library, logs through plain files ---
cap_worker() { ( cd "$FIX" && ORCH_PROJECT_ROOT="$FIX" bash -c "source '$REPO_ROOT/orchestration/lib/session-cap.sh'; session_cap_set_worker '$1' '$2'" ) >/dev/null 2>&1; }
cap_project() { ( cd "$FIX" && ORCH_PROJECT_ROOT="$FIX" bash -c "source '$REPO_ROOT/orchestration/lib/session-cap.sh'; session_cap_set_project '$1'" ) >/dev/null 2>&1; }
no_caps() { sqlite3 "$DB" "UPDATE sessions SET cap_usd = NULL; DELETE FROM project_cap;"; }
INIT='{"type":"system","subtype":"init","model":"claude-sonnet-5-5"}'
res() { printf '{"type":"result","subtype":"success","model_usage_since_last_result":{"%s":{"inputTokens":1,"outputTokens":1,"cacheReadInputTokens":0,"cacheCreationInputTokens":0,"costUSD":%s}}}\n' "${2:-claude-sonnet-5-5}" "$1"; }
# mklog label line...: a fresh log; the sidecar and notes of the old one go too
mklog() {
    local d="$FIX/.claude/sessions/$1"; shift
    mkdir -p "$d"; rm -f "$d/spend-state.json" "$d/cap-notes.json"
    printf '%s\n' "$@" > "$d/out.jsonl"
}
addlog() { local f="$FIX/.claude/sessions/$1/out.jsonl"; shift; printf '%s\n' "$@" >> "$f"; }
op_row() { awk -F'\t' -v n="$1" '$1==n {print $2}' "$OPS"; }

now_ms() { perl -MTime::HiRes=time -e 'printf "%d", time*1000'; }
payload() { # event cwd [session_id] -> a hook payload
    if [ "$1" = UserPromptSubmit ]; then
        jq -nc --arg e "$1" --arg c "$2" --arg s "${3:-sess-1}" '{session_id:$s,cwd:$c,hook_event_name:$e,prompt:"go on"}'
    else
        jq -nc --arg e "$1" --arg c "$2" --arg s "${3:-sess-1}" '{session_id:$s,cwd:$c,hook_event_name:$e,tool_name:"Bash",tool_input:{command:"ls"}}'
    fi
}
# cw_run payload [path] [deadline] [script] -> CW_OUT, CW_RC
cw_run() {
    CW_OUT=$(cd "$PLAIN" && printf '%s' "$1" | env PATH="${2:-$STUB:$PATH}" ${3:+CAP_HOLD_DEADLINE_SECS=$3} bash "${4:-$HOOK}" 2>/dev/null)
    CW_RC=$?
}
# cw_start payload [path] [deadline] [script] -> CW_PID, CW_OUTF (perl keeps SIGINT default)
cw_start() {
    local in; in=$(mktemp "$SCRATCH/in.XXXXXX"); CW_OUTF=$(mktemp "$SCRATCH/out.XXXXXX")
    printf '%s' "$1" > "$in"
    (
        cd "$PLAIN" || exit 1
        [ -n "${3:-}" ] && export CAP_HOLD_DEADLINE_SECS="$3"
        export PATH="${2:-$STUB:$PATH}"
        exec perl -e '$SIG{INT}="DEFAULT"; exec @ARGV' bash "${4:-$HOOK}" < "$in" > "$CW_OUTF" 2>/dev/null
    ) &
    CW_PID=$!
    CW_PIDS="$CW_PIDS $CW_PID"
}
cw_alive() { local st; st=$(ps -o stat= -p "$1" 2>/dev/null); [ -n "$st" ] && [[ "$st" != Z* ]]; }
cw_wait_gone() { local n=$(( $2 * 10 )); while [ "$n" -gt 0 ] && cw_alive "$1"; do sleep 0.1; n=$((n - 1)); done; cw_alive "$1" && return 1; wait "$1" 2>/dev/null; CW_WRC=$?; return 0; }
cw_pending() { ls "$HOLD"/cap-*.pending 2>/dev/null; }
cw_wait_pending() { local n=$(( $2 * 10 )); while [ "$n" -gt 0 ] && [ "$(cw_pending | grep -c .)" -lt "$1" ]; do sleep 0.1; n=$((n - 1)); done; [ "$(cw_pending | grep -c .)" -ge "$1" ]; }
cw_decide() { printf '%s %s\n' "$2" "$3" > "$HOLD/.t.$1" && mv -f "$HOLD/.t.$1" "$HOLD/$1.decision"; }
cw_reset() { rm -f "$HOLD"/* "$HOLD"/.t.* 2>/dev/null; }
is_pre_deny() { [ -n "$1" ] && printf '%s' "$1" | jq -e '.hookSpecificOutput.hookEventName == "PreToolUse" and .hookSpecificOutput.permissionDecision == "deny" and (.hookSpecificOutput.permissionDecisionReason | length > 0)' >/dev/null 2>&1; }
is_prompt_block() { [ -n "$1" ] && printf '%s' "$1" | jq -e '.decision == "block" and (.reason | length > 0)' >/dev/null 2>&1; }
is_silent() { [ "$CW_RC" = 0 ] && [ -z "$CW_OUT" ]; }
block_rc() { [ "$CW_RC" = 0 ] && is_prompt_block "$CW_OUT"; }
timed_out_deny() { [ "$CW_RC" = 0 ] && is_pre_deny "$CW_OUT" && [[ "$CW_OUT" == *'timed out after 2 seconds'* ]]; }

# expect_hold scenario [path] [script]: a PreToolUse from the live worker holds with the
# row's op line, scope unknown rows are Stopped (deny) and must be denied.
expect_hold() {
    local name="$1" want f
    want=$(op_row "$name")
    cw_reset
    cw_start "$(payload PreToolUse "$LIVE_WT")" "${2:-}" "" "${3:-}"
    if cw_wait_pending 1 8; then
        f=$(cw_pending | head -1)
        check "$name: pending op line equals the fixture row" [ "$(tail -n +7 "$f")" = "$want" ]
        check "$name: the id is a valid cap- hold id" bash -c "source '$REPO_ROOT/orchestration/lib/gate-hold.sh'; id=\$(basename '$f' .pending); gate_hold_id_valid \"\$id\" && [[ \"\$id\" == cap-* ]]"
        cw_decide "$(basename "$f" .pending)" deny "$(sed -n 2p "$f")"
        cw_wait_gone "$CW_PID" 4
        check "$name: a deny decision denies it" is_pre_deny "$(cat "$CW_OUTF")"
    else
        fail "$name: no pending record appeared"; kill "$CW_PID" 2>/dev/null
    fi
}

FIXSUM_BEFORE=$(cksum "$OPS")

# --- quiet exits: nothing printed, no hold ---
no_caps; mklog live "$INIT" "$(res 4.92)"
cw_run "$(payload PreToolUse "$LIVE_WT")"
check "a worker with no caps prints nothing" is_silent
cap_worker live 5
cw_run "$(payload PreToolUse "$PLAIN")"
check "a cwd that is not under a worktree prints nothing at once" is_silent
cw_run "$(payload PreToolUse "$SCRATCH/x/.claude/worktrees/nowhere")"
check "a worktree path that is no live worker prints nothing" is_silent
cw_run "$(payload PreToolUse "$FIX/.claude/worktrees")"
check "the worktrees folder itself (no worker) prints nothing" is_silent
cw_run "$(payload PostToolUse "$LIVE_WT")"
check "another event prints nothing" is_silent
cw_run 'not json /.claude/worktrees/'
check "garbage naming a worktree (no cwd to hold on) is denied with a fixed reason, exit 0" block_rc
check "no case so far left a pending record" [ -z "$(cw_pending)" ]

# --- AC3: over the worker cap holds before the call, with the exact op line ---
cw_reset
cw_start "$(payload PreToolUse "$LIVE_WT")"
if cw_wait_pending 1 8; then
    F=$(cw_pending | head -1)
    check "over-worker-cap: pending op line equals the fixture row" [ "$(tail -n +7 "$F")" = "$(op_row over-worker-cap)" ]
    check "over-worker-cap: the record carries the worker label and cwd" [ "$(sed -n 1p "$F")" = live -a "$(sed -n 5p "$F")" = "$LIVE_WT" ]
    check "over-worker-cap: still held, no output yet" cw_alive "$CW_PID"
    # one raise frees every held call: a second held call of the same worker
    cw_start "$(payload PreToolUse "$LIVE_WT" sess-2)"; CW_PID2=$CW_PID; CW_OUTF2=$CW_OUTF
    cw_wait_pending 2 8
    check "two parallel holds of one worker" [ "$(cw_pending | grep -c .)" = 2 ]
    T0=$(now_ms); cap_worker live 20
    cw_wait_gone "$CW_PID2" 5; cw_wait_gone "$CW_PID" 5
    EL=$(( $(now_ms) - T0 ))
    check "raising the cap releases both holds with no output and exit 0 ($EL ms)" \
        [ -z "$(cat "$CW_OUTF")" -a -z "$(cat "$CW_OUTF2")" -a "$EL" -lt 5500 ]
    check "release: no pending record is left" [ -z "$(cw_pending)" ]
else
    fail "over-worker-cap: no pending record appeared"; kill "$CW_PID" 2>/dev/null
fi

# --- the deny decision (Stop) denies, in both event shapes ---
cap_worker live 5
for EV in PreToolUse UserPromptSubmit; do
    cw_reset
    cw_start "$(payload "$EV" "$LIVE_WT")"
    if cw_wait_pending 1 8; then
        F=$(cw_pending | head -1)
        cw_decide "$(basename "$F" .pending)" deny "$(sed -n 2p "$F")"
        cw_wait_gone "$CW_PID" 4
        if [ "$EV" = PreToolUse ]; then check "deny decision: PreToolUse prints a deny with a reason" is_pre_deny "$(cat "$CW_OUTF")"
        else check "deny decision: UserPromptSubmit prints a block with a reason" is_prompt_block "$(cat "$CW_OUTF")"; fi
        check "deny decision ($EV): the pending record is gone" [ -z "$(cw_pending)" ]
    else
        fail "deny decision ($EV): no pending record appeared"; kill "$CW_PID" 2>/dev/null
    fi
done

# --- an allow decision never lets a cap hold pass ---
cw_reset
cw_start "$(payload PreToolUse "$LIVE_WT")"
if cw_wait_pending 1 8; then
    F=$(cw_pending | head -1)
    cw_decide "$(basename "$F" .pending)" allow "$(sed -n 2p "$F")"
    cw_wait_gone "$CW_PID" 4
    check "an allow decision is still a deny" is_pre_deny "$(cat "$CW_OUTF")"
else
    fail "allow decision: no pending record appeared"; kill "$CW_PID" 2>/dev/null
fi

# --- the deadline denies and says the hold timed out ---
cw_reset
cw_run "$(payload PreToolUse "$LIVE_WT")" "" 2
check "deadline: a deny that says it timed out, exit 0" timed_out_deny
check "deadline: no pending record is left" [ -z "$(cw_pending)" ]

# --- a worker whose out log was removed still counts its spend (the sidecar stays) ---
rm -f "$FIX/.claude/sessions/live/out.jsonl"
cap_worker live 4.9
cw_reset; cw_start "$(payload PreToolUse "$LIVE_WT")"
if cw_wait_pending 1 8; then
    F=$(cw_pending | head -1)
    check "removed log: the banked 4.92 still holds a 4.90 cap" [ "$(tail -n +7 "$F")" = 'cap: scope=worker spend=4.92 margin=0.00 cap=4.90 why=over-worker-cap' ]
    cw_decide "$(basename "$F" .pending)" deny "$(sed -n 2p "$F")"; cw_wait_gone "$CW_PID" 4
else
    fail "removed log: no pending record appeared"; kill "$CW_PID" 2>/dev/null
fi

# --- the project cap: a removed second worker's sidecar is counted ---
no_caps; mklog live "$INIT" "$(res 3.00)"; mklog other "$INIT" "$(res 2.00)"
node "$REPO_ROOT/orchestration/lib/session-spend.js" totals "$FIX/.claude/sessions/other/out.jsonl" --state "$FIX/.claude/sessions/other/spend-state.json" >/dev/null
rm -f "$FIX/.claude/sessions/other/out.jsonl"
cap_project 5.05
expect_hold over-project-cap

# removing the project cap releases a call held by it
cw_reset
cw_start "$(payload PreToolUse "$LIVE_WT")"
if cw_wait_pending 1 8; then
    ( cd "$FIX" && ORCH_PROJECT_ROOT="$FIX" bash -c "source '$REPO_ROOT/orchestration/lib/session-cap.sh'; session_cap_clear_project" ) >/dev/null 2>&1
    cw_wait_gone "$CW_PID" 5
    check "removing the project cap releases the hold with no output and exit 0" [ -z "$(cat "$CW_OUTF")" -a -z "$(cw_pending)" ]
else
    fail "remove release: no pending record appeared"; kill "$CW_PID" 2>/dev/null
fi
cw_reset

# --- AC6: whatever cannot be computed holds with scope unknown ---
no_caps; cap_worker live 5
mklog live "$INIT" '{"type":"result","subtype":"success"}'
expect_hold no-usage
mklog live "$INIT" "$(res 1 no-such-model)"
expect_hold unpriced-model
rm -rf "$FIX/.claude/sessions/live"
expect_hold unreadable-log
# a crash of the check: a copy of the hook with a price table that cannot be read
LAY="$SCRATCH/lay"; mkdir -p "$LAY/hooks"; cp -R "$REPO_ROOT/orchestration/lib" "$LAY/lib"; cp "$HOOK" "$LAY/hooks/"
printf 'not json' > "$LAY/price-table.json"
mklog live "$INIT" "$(res 1)"
expect_hold check-failed "" "$LAY/hooks/worker-cap.sh"
# a database the caps cannot be read from: the project cap table is gone
FIX_SAVE="$FIX"; HOLD_SAVE="$HOLD"; DB_SAVE="$DB"; LIVE_SAVE="$LIVE_WT"
FIX="$SCRATCH/repo2"; new_fixture "$FIX"; FIX=$(cd "$FIX" && pwd -P)
LIVE_WT="$FIX/.claude/worktrees/live"; HOLD="$FIX/.claude/gate-holds"; mkdir -p "$HOLD"; DB="$FIX/.claude/session-state.db"
sqlite3 "$DB" "DROP TABLE project_cap;"
expect_hold no-database
# D-11: the lookup itself cannot read the db (not a SQLite file): the worker is held, not allowed
FIX="$SCRATCH/repo3"; new_fixture "$FIX"; FIX=$(cd "$FIX" && pwd -P)
LIVE_WT="$FIX/.claude/worktrees/live"; HOLD="$FIX/.claude/gate-holds"; mkdir -p "$HOLD"; DB="$FIX/.claude/session-state.db"
printf 'this is not a sqlite file' > "$DB"
expect_hold no-database
FIX="$FIX_SAVE"; HOLD="$HOLD_SAVE"; DB="$DB_SAVE"; LIVE_WT="$LIVE_SAVE"

# --- no node reachable: a capped worker holds with the fixed op; no cap prints nothing ---
NONODE="$STUB:/usr/bin:/bin"
if PATH="$NONODE" command -v node >/dev/null 2>&1; then
    echo "SKIP: node-missing (a node is on $NONODE, so the missing-node path cannot be reached here)"
else
    no_caps; cap_worker live 5; mklog live "$INIT" "$(res 1)"
    expect_hold node-missing "$NONODE"
    no_caps
    cw_run "$(payload PreToolUse "$LIVE_WT")" "$NONODE"
    check "no node, worker with no cap: prints nothing" is_silent
fi

# --- AC7: the turn note. additionalContext inside hookSpecificOutput, never a permissionDecision ---
# note_is event spent left: the output is exactly one context object with that note
note_is() {
    local re='^Budget: \$'"$2"' spent, \$'"$3"' left \(worker cap \$5\.00\), [0-9]+(s|m|h[0-9]{2}m) elapsed$'
    [ -n "$CW_OUT" ] && printf '%s' "$CW_OUT" | jq -e --arg e "$1" --arg re "$re" \
        '(keys == ["hookSpecificOutput"]) and (.hookSpecificOutput | keys == ["additionalContext","hookEventName"]) and .hookSpecificOutput.hookEventName == $e and (.hookSpecificOutput.additionalContext | test($re))' >/dev/null 2>&1
}
released_note() {
    printf '%s' "$CW_OUT" | jq -e '.hookSpecificOutput.hookEventName == "UserPromptSubmit" and (.hookSpecificOutput.additionalContext | startswith("Budget: $4.75 spent")) and (has("decision") | not)' >/dev/null 2>&1
}
no_caps; cap_worker live 5; mklog live "$INIT" "$(res 1.00)"
cw_run "$(payload UserPromptSubmit "$LIVE_WT")"
check "note: the first turn of a capped worker gets spend, budget left and elapsed time" note_is UserPromptSubmit 1.00 4.00
cw_run "$(payload UserPromptSubmit "$LIVE_WT")"
check "note: a second user prompt gets it again" note_is UserPromptSubmit 1.00 4.00
cw_run "$(payload PreToolUse "$LIVE_WT")"
check "note: a tool call under 50% prints nothing" is_silent
addlog live "$(res 1.50)"
cw_run "$(payload PreToolUse "$LIVE_WT")"
check "note: a tool call passing 50% gets the note once" note_is PreToolUse 2.50 2.50
cw_run "$(payload PreToolUse "$LIVE_WT")"
check "note: the next tool call at 50% prints nothing" is_silent
addlog live "$(res 1.50)"
cw_run "$(payload PreToolUse "$LIVE_WT")"
check "note: passing 80% gets the note, once" note_is PreToolUse 4.00 1.00
cw_run "$(payload PreToolUse "$LIVE_WT")"
check "note: the next tool call at 80% prints nothing" is_silent
addlog live "$(res 0.75)"
cw_run "$(payload PreToolUse "$LIVE_WT")"
check "note: passing 95% gets the note, once" note_is PreToolUse 4.75 0.25
cw_run "$(payload PreToolUse "$LIVE_WT")"
check "note: the next tool call at 95% prints nothing" is_silent
no_caps
cw_run "$(payload UserPromptSubmit "$LIVE_WT")"
check "note: a worker with no caps gets none" is_silent
# a prompt held and then released by a raise gets its note too
cap_worker live 4.8
cw_reset; cw_start "$(payload UserPromptSubmit "$LIVE_WT")"
if cw_wait_pending 1 8; then
    cap_worker live 10; cw_wait_gone "$CW_PID" 6
    CW_OUT=$(cat "$CW_OUTF"); CW_RC=0
    check "note: a prompt released by a raise prints its note, no deny" released_note
else
    fail "note: no pending record appeared"; kill "$CW_PID" 2>/dev/null
fi

# --- the report tool is never held (Phase 3, REPORT-01); every other call of the worker still is ---
REPORT_TOOL=mcp__helm-report__report_problem
rx_payload() { # event tool command -> a payload of the live worker
    jq -nc --arg e "$1" --arg c "$LIVE_WT" --arg t "$2" --arg cmd "$3" '{session_id:"sess-1",cwd:$c,hook_event_name:$e,tool_name:$t,tool_input:{command:$cmd}}'
}
# rx_held name payload [path] [script]: the call holds (a pending record with the over-worker-cap op line), then is denied to clean up
rx_held() {
    local F
    cw_reset; cw_start "$2" "${3:-}" "" "${4:-}"
    if cw_wait_pending 1 8; then
        F=$(cw_pending | head -1)
        check "$1" [ "$(tail -n +7 "$F")" = "$(op_row over-worker-cap)" ]
        cw_decide "$(basename "$F" .pending)" deny "$(sed -n 2p "$F")"; cw_wait_gone "$CW_PID" 4
    else
        fail "$1: no pending record appeared"; kill "$CW_PID" 2>/dev/null
    fi
}
rx_state() { no_caps; cap_worker live 5; mklog live "$INIT" "$(res 4.92)"; cw_reset; }
rx_state
cw_run "$(rx_payload PreToolUse "$REPORT_TOOL" '')"
check "report-exempt: the report call of a worker over its cap prints nothing and exits 0" is_silent
check "report-exempt: the report call leaves no pending hold record" [ -z "$(cw_pending)" ]
rx_held "report-exempt: another tool of the same worker still holds with the cap op line" "$(rx_payload PreToolUse Bash 'ls')"
rx_held "report-exempt: a Bash call whose command names the report tool still holds" "$(rx_payload PreToolUse Bash "echo $REPORT_TOOL")"
rx_held "report-exempt: a lookalike tool name still holds" "$(rx_payload PreToolUse "${REPORT_TOOL}_x" 'ls')"
cw_reset; cw_start "$(rx_payload UserPromptSubmit "$REPORT_TOOL" '')"
if cw_wait_pending 1 8; then
    pass "report-exempt: a UserPromptSubmit of the same worker still holds"
    F=$(cw_pending | head -1); cw_decide "$(basename "$F" .pending)" deny "$(sed -n 2p "$F")"; cw_wait_gone "$CW_PID" 4
else
    fail "report-exempt: a UserPromptSubmit of the same worker did not hold"; kill "$CW_PID" 2>/dev/null
fi
# a worker whose cap check cannot run (the price table is unreadable) can still report
mklog live "$INIT" "$(res 1)"; cw_reset
cw_run "$(rx_payload PreToolUse "$REPORT_TOOL" '')" "" "" "$LAY/hooks/worker-cap.sh"
check "report-exempt: the report call passes for a check-failed worker" is_silent
if PATH="$NONODE" command -v node >/dev/null 2>&1; then
    echo "SKIP: report-exempt no-node (a node is on $NONODE)"
else
    rx_state
    cw_run "$(rx_payload PreToolUse "$REPORT_TOOL" '')" "$NONODE"
    check "report-exempt: the report call passes with no node reachable" is_silent
fi
no_caps

check "cap-hold-ops.tsv has one row per scenario" [ "$(grep -c . "$OPS")" = 8 ]
check "the hook and this test never wrote the fixture file" [ "$(cksum "$OPS")" = "$FIXSUM_BEFORE" ]

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
