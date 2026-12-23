#!/bin/bash
# test/test-real-claude-code-mode-interrupt.sh
# Real-claude proof that an interrupt stops a running REPL script (phase 1, plan 2, task 2).
# Stop in Helm sends this control line; a script that kept running would outlive Stop.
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

SCRATCH="$(mktemp -d /tmp/rci.XXXXXX)" || exit 1
SOCK="rci-$$"
export ORCH_TMUX_SOCKET="$SOCK"
unset TMUX
t() { tmux -L "$SOCK" "$@"; }
LABEL="rci-worker"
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

FIX="$(cd "$SCRATCH" && mkdir -p proj && cd proj && pwd -P)"
git -C "$FIX" init -q -b main
git -C "$FIX" config user.email t@example.com
git -C "$FIX" config user.name Test
echo root > "$FIX/README.md"
git -C "$FIX" add README.md && git -C "$FIX" commit -q -m init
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
ticks() { if [ -f "$TICKS" ]; then wc -l <"$TICKS" | tr -d ' '; else echo 0; fi; }
two_ticks() { [ "$(ticks)" -ge 2 ]; }

( cd "$FIX" && DISPATCH_CODE_MODE=1 DISPATCH_MODEL=sonnet bash "$DISPATCH" "$LABEL" "Code Mode interrupt check" ) >"$SCRATCH/dispatch.out" 2>&1 \
    || { fail "dispatch failed: $(head -c 300 "$SCRATCH/dispatch.out")"; exit 1; }
wait_for 60 has_sid || { fail "no claude_session_id on the row within 60s"; exit 1; }
TICKS="$(row worktree_path)/ticks.txt"

CALLS=15
PAUSE=4
stream_json_user_line "Use the REPL tool: write ONE script with a for loop of $CALLS iterations. Each iteration awaits one call of the shell tool your hooks allow that runs exactly: sleep $PAUSE; echo tick >> ticks.txt . One shell call per iteration, strictly one after another, never in parallel, never in the background, never as one shell loop. Do it all in that single REPL call, then reply DONE." >> "$INBOX"
wait_for 120 two_ticks || { fail "the series never reached its second line"; exit 1; }
N0="$(ticks)"
BEFORE="$(results)"
jq -nc '{type:"control_request",request_id:"int-1",request:{subtype:"interrupt"}}' >> "$INBOX"
wait_for 15 have_results $((BEFORE + 1))
AFTER="$(results)"
WAIT=$((CALLS * PAUSE + 10))
sleep "$WAIT"
N1="$(ticks)"
echo "lines at the interrupt: $N0; after ${WAIT}s: $N1 (series of $CALLS calls)"
if [ "$N0" -lt $((CALLS / 2)) ] && [ $((N1 - N0)) -le 1 ]; then
    pass "the file stopped growing after the interrupt"
else
    fail "the script kept running after the interrupt, or the interrupt came too late"
fi
[ "$AFTER" -gt "$BEFORE" ] && pass "a result line follows the interrupt" || fail "no result line within 15s of the interrupt"

BEFORE="$(results)"
stream_json_user_line "Do not run anything. Reply with the single word pong." >> "$INBOX"
wait_for 90 have_results $((BEFORE + 1))
if [ "$(results)" -gt "$BEFORE" ] && [ "$(jq -r 'select(.type == "result") | .subtype' "$OUT" | tail -1)" = success ]; then
    pass "the next message is answered"
else
    fail "no successful answer to the next message"
fi

# The series must have run inside a REPL call, or this proves nothing. Checked after the
# next message: an interrupted script's inner lines reach the out log only then.
sleep 2
TR="$(ls "$HOME/.claude/projects"/*/"$(row claude_session_id)".jsonl 2>/dev/null | head -1)"
IN_REPL="$(jq -r 'select(.type == "assistant") | .message.content[]? | select(.type == "tool_use" and .name == "REPL" and (.input | tostring | contains("ticks.txt"))) | .id' "$TR" 2>/dev/null | wc -l | tr -d ' ')"
INNER="$(jq -r 'select(.type == "assistant") | .message.content[]? | select(.type == "tool_use" and (.input | tostring | contains("echo tick"))) | .id | select(startswith("toolu_cc_"))' "$OUT" 2>/dev/null | wc -l | tr -d ' ')"
DIRECT="$(jq -r 'select(.type == "assistant") | .message.content[]? | select(.type == "tool_use" and .name != "REPL" and .name != "SendMessage" and (.input | tostring | contains("echo tick"))) | .id | select(startswith("toolu_cc_") | not)' "$OUT" 2>/dev/null | wc -l | tr -d ' ')"
if [ "$IN_REPL" -ge 1 ] && [ "$INNER" -ge 2 ] && [ "$DIRECT" = 0 ]; then
    pass "the series ran inside a REPL call ($INNER calls with toolu_cc_ ids, transcript $TR)"
else
    fail "series not shown to be inside REPL: $IN_REPL REPL calls, $INNER inner calls, $DIRECT direct calls"
fi
echo "COST: total_cost_usd=$(jq -r 'select(.type == "result") | .total_cost_usd' "$OUT" 2>/dev/null | tail -1)"

[ $FAILS -eq 0 ]
