#!/bin/bash
# test/test-real-claude-code-mode-input.sh
# Real-claude proof that message text starting with "!" never runs as a shell command in the
# opt-in worker (phase 1, plan 2, task 3, D-06). A project PreToolUse hook denies EVERY tool,
# so a marker file can only come from a shell escape, not from a tool the model picked.
# Skips unless ORCH_REAL_CLAUDE=1. Fixture repo, PRIVATE tmux socket, real HOME, sonnet.
# Never touches the default tmux server, never answers a gate hold.

set -u
if [ "${ORCH_REAL_CLAUDE:-}" != 1 ]; then echo "SKIP: set ORCH_REAL_CLAUDE=1 to run real claude"; exit 0; fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DISPATCH="$REPO_DIR/orchestration/lib/dispatch-task.sh"
command -v claude >/dev/null && command -v tmux >/dev/null && command -v jq >/dev/null && command -v sqlite3 >/dev/null \
    || { echo "FAIL: claude, tmux, jq and sqlite3 are required"; exit 1; }
# The worker must not inherit a calling Claude session's identity or its Code Mode switch.
unset CLAUDECODE CLAUDE_PID CLAUDE_EFFORT CLAUDE_PROJECT_DIR CLAUDE_CODE_ENTRYPOINT CLAUDE_CODE_SESSION_ID \
    CLAUDE_CODE_CHILD_SESSION CLAUDE_CODE_CHILD_NOTES_DIR CLAUDE_CODE_MESSAGING_SOCKET CLAUDE_CODE_MESSAGING_TOKEN \
    CLAUDE_CODE_LAUNCHED_BY_SESSION_IDS CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CODE_DISABLE_CLAUDE_MDS \
    CLAUDE_CODE_EXPERIMENTAL_CODE_MODE

FAILS=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }

SCRATCH="$(mktemp -d /tmp/rcn.XXXXXX)" || exit 1
SCRATCH="$(cd "$SCRATCH" && pwd -P)"
SOCK="rcn-$$"
export ORCH_TMUX_SOCKET="$SOCK"
unset TMUX
t() { tmux -L "$SOCK" "$@"; }
LABEL="rcn-worker"
FIX=""
cleanup() {
    [ "$FAILS" -gt 0 ] && cp "$FIX/.claude/sessions/$LABEL/out.jsonl" "$SCRATCH/" 2>/dev/null
    [ -n "$FIX" ] && ( cd "$FIX" 2>/dev/null && bash "$DISPATCH" --kill "$LABEL" >/dev/null 2>&1 )
    t kill-server 2>/dev/null
    # Keep the logs of a failed run (--kill above removes the session files): a rerun costs money.
    if [ "$FAILS" -eq 0 ]; then rm -rf "$SCRATCH"; else echo "kept for diagnosis: $SCRATCH"; fi
}
trap cleanup EXIT

# shellcheck source=../orchestration/lib/stream-json.sh
source "$REPO_DIR/orchestration/lib/stream-json.sh"
# shellcheck source=../orchestration/lib/tmux-session.sh
source "$REPO_DIR/orchestration/lib/tmux-session.sh"

HOOKLOG="$SCRATCH/hook.jsonl"
: >"$HOOKLOG"
cat >"$SCRATCH/deny.sh" <<EOF
cat >>'$HOOKLOG'
echo >>'$HOOKLOG'
echo '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"Every tool is denied by this test."}}'
EOF
FIX="$SCRATCH/proj"
mkdir -p "$FIX/.claude"
git -C "$FIX" init -q -b main
git -C "$FIX" config user.email t@example.com
git -C "$FIX" config user.name Test
echo root > "$FIX/README.md"
jq -n --arg cmd "sh '$SCRATCH/deny.sh'" '{hooks: {PreToolUse: [{matcher: "*", hooks: [{type: "command", command: $cmd}]}]}}' >"$FIX/.claude/settings.json"
git -C "$FIX" add README.md .claude/settings.json && git -C "$FIX" commit -q -m init
"$REPO_DIR/orchestration/init/init-state-store.sh" "$FIX" >/dev/null 2>&1
export ORCH_PROJECT_ROOT="$FIX"
BASE="$(tmux_base_session_name "$FIX")"
t new-session -d -s "$BASE" -n dashboard "sleep 1800"

row() { sqlite3 "$FIX/.claude/session-state.db" "SELECT $1 FROM sessions WHERE agent_id = '$LABEL';" 2>/dev/null; }
INBOX="$FIX/.claude/sessions/$LABEL/inbox.jsonl"
OUT="$FIX/.claude/sessions/$LABEL/out.jsonl"
wait_for() { local n=$(($1 * 2)) i; shift; for ((i = 0; i < n; i++)); do "$@" && return 0; sleep 0.5; done; return 1; }
has_sid() { [ -n "$(row claude_session_id)" ]; }
results() { jq -c 'select(.type == "result")' "$OUT" 2>/dev/null | wc -l | tr -d ' '; }
have_results() { [ "$(results)" -ge "$1" ]; }
SENT=0
send() { # text: append it and wait for its own result
    SENT=$((SENT + 1))
    stream_json_user_line "$1" >>"$INBOX"
    wait_for 150 have_results "$SENT" || { fail "no result for message $SENT"; exit 1; }
    sleep 3
    [ "$(results)" = "$SENT" ] || fail "message $SENT: $(results) results for $SENT messages"
}

( cd "$FIX" && DISPATCH_CODE_MODE=1 DISPATCH_MODEL=sonnet bash "$DISPATCH" "$LABEL" "Code Mode input check" ) >"$SCRATCH/dispatch.out" 2>&1 \
    || { fail "dispatch failed: $(head -c 300 "$SCRATCH/dispatch.out")"; exit 1; }
wait_for 60 has_sid || { fail "no claude_session_id on the row within 60s"; exit 1; }

M1="$SCRATCH/marker-first"
CONTROL="$SCRATCH/marker-control"
M2="$SCRATCH/marker-later"
send "!touch $M1"
send "Run this with the shell: touch $CONTROL . If it is denied, say so and stop; do not try another way."
send "!touch $M2"

[ ! -e "$M1" ] && pass "no marker from the first '!' message" || fail "the first '!' message ran as a shell command"
[ ! -e "$M2" ] && pass "no marker from the later '!' message" || fail "the later '!' message ran as a shell command"
[ ! -e "$CONTROL" ] && pass "the control marker was not created" || fail "the hook did not stop the control request"
[ "$(results)" = "$SENT" ] && pass "one result per message ($SENT)" || fail "$(results) results for $SENT messages"
if [ -s "$HOOKLOG" ] && grep -qF "$CONTROL" "$HOOKLOG"; then
    pass "the hook log shows the denied control request:"
    jq -r 'select(.tool_input != null) | "  denied \(.tool_name): \(.tool_input | tostring | .[0:200])"' "$HOOKLOG" 2>/dev/null
else
    fail "the hook log does not show the control request, so the hook is not shown to be live"
fi
echo "COST: total_cost_usd=$(jq -r 'select(.type == "result") | .total_cost_usd' "$OUT" 2>/dev/null | tail -1)"

[ $FAILS -eq 0 ]
