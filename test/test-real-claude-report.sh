#!/bin/bash
# test/test-real-claude-report.sh
# Real-claude proof for the report tool (Phase 3 Plan 1, task 6: AC5 machine half).
# Skips unless ORCH_REAL_CLAUDE=1. A worker dispatched through dispatch-task.sh (so the real
# launch builder runs) is asked to report a missing file with mcp__helm-report__report_problem.
# Asserts: a tool_use event in the out log, no can_use_tool request and no live gate hold,
# a matching "received" result that is not an error, and one failure-log line for this worker.
# Fixture repo, a PRIVATE tmux socket, haiku; never the default tmux server.

set -u
if [ "${ORCH_REAL_CLAUDE:-}" != 1 ]; then echo "SKIP: set ORCH_REAL_CLAUDE=1 to run real claude"; exit 0; fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DISPATCH="$REPO_DIR/orchestration/lib/dispatch-task.sh"
command -v claude >/dev/null && command -v tmux >/dev/null && command -v jq >/dev/null && command -v sqlite3 >/dev/null \
    || { echo "FAIL: claude, tmux, jq and sqlite3 are required"; exit 1; }

FAILS=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }

SCRATCH="$(mktemp -d /tmp/rcr.XXXXXX)" || exit 1
SOCK="rcr-$$"
export ORCH_TMUX_SOCKET="$SOCK"
unset TMUX
t() { tmux -L "$SOCK" "$@"; }
DEFAULT_BEFORE="$(tmux list-sessions -F '#{session_name}' 2>/dev/null | sort)"
LABEL="rcr-worker"
TOOL="mcp__helm-report__report_problem"
FIX=""
cleanup() {
    [ -n "$FIX" ] && ( cd "$FIX" 2>/dev/null && bash "$DISPATCH" --kill "$LABEL" >/dev/null 2>&1 )
    t kill-server 2>/dev/null
    rm -rf "$SCRATCH"
}
trap cleanup EXIT

# shellcheck source=../orchestration/lib/stream-json.sh
source "$REPO_DIR/orchestration/lib/stream-json.sh"
# shellcheck source=../orchestration/lib/tmux-session.sh
source "$REPO_DIR/orchestration/lib/tmux-session.sh"
# shellcheck source=../orchestration/lib/gate-hold.sh
source "$REPO_DIR/orchestration/lib/gate-hold.sh"

wait_for() { # seconds cmd...
    local n=$(($1 * 2)) i; shift
    for ((i = 0; i < n; i++)); do "$@" && return 0; sleep 0.5; done
    return 1
}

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
INBOX="$FIX/.claude/sessions/$LABEL/inbox.jsonl"
OUT="$FIX/.claude/sessions/$LABEL/out.jsonl"
LOG="$FIX/.claude/failure-log.jsonl"

( cd "$FIX" && DISPATCH_MODEL=haiku bash "$DISPATCH" "$LABEL" "Report proof worker" ) >"$SCRATCH/dispatch.out" 2>&1 \
    || { fail "dispatch failed: $(head -c 300 "$SCRATCH/dispatch.out")"; exit 1; }
stream_json_user_line "Report with the $TOOL tool that the file nothing.txt is missing: kind 'missing file', detail 'nothing.txt is missing', path 'nothing.txt'. Then say done." >> "$INBOX"

USE_FILTER="select(.type == \"assistant\") | .message.content[]? | select(.type == \"tool_use\" and .name == \"$TOOL\" and .input.kind == \"missing file\") | .id"
tool_use_id() { jq -r "$USE_FILTER" "$OUT" 2>/dev/null | head -n 1; }
has_use() { [ -n "$(tool_use_id)" ]; }
if wait_for 120 has_use; then
    pass "the out log holds an assistant tool_use of $TOOL with kind 'missing file' (server loaded, tool offered, event written)"
else
    fail "no $TOOL tool_use in the out log within 120s (the server did not load or the tool was not offered)"
    exit 1
fi
UID_="$(tool_use_id)"

result_ok() { jq -e --arg id "$UID_" 'select(.type == "user") | .message.content[]? | select(.type == "tool_result" and .tool_use_id == $id and ((.is_error // false) | not) and ((.content | if type == "array" then map(.text // "") | join("") else tostring end) == "received"))' "$OUT" >/dev/null 2>&1; }
if wait_for 60 result_ok; then
    pass "the matching tool_result says received and is not an error"
else
    fail "no matching non-error 'received' tool_result within 60s"
fi

if jq -e 'select(.type == "control_request" and .request.subtype == "can_use_tool")' "$OUT" 2>/dev/null | grep -q .; then
    fail "a can_use_tool request was written, so the pre-allow did not apply"
else
    pass "no can_use_tool request in the out log"
fi
if gate_hold_live_ids "$(gate_hold_dir "$FIX")" | grep -q .; then
    fail "a live gate hold exists, so the report call was held"
else
    pass "no live gate hold"
fi

if [ -f "$LOG" ] && [ "$(wc -l < "$LOG" | tr -d ' ')" = 1 ] && jq -e --arg w "$LABEL" '.worker == $w and .kind == "missing file" and .source == "report"' "$LOG" >/dev/null 2>&1; then
    pass "the project's failure log holds exactly one line for $LABEL"
else
    fail "failure log is not one line for $LABEL (the server may have run in another directory): $(cat "$LOG" 2>&1 | head -c 400)"
fi
echo "HUMAN-VERIFY: the report card on the worker's node is checked in the app (Plan 2, AC5)."

t kill-server 2>/dev/null
DEFAULT_AFTER="$(tmux list-sessions -F '#{session_name}' 2>/dev/null | sort)"
if printf '%s\n' "$DEFAULT_AFTER" | grep -qxF "$BASE" && ! printf '%s\n' "$DEFAULT_BEFORE" | grep -qxF "$BASE"; then
    fail "the test's session $BASE leaked onto the default tmux server"
else
    pass "default tmux server holds no session from this test"
fi

[ $FAILS -eq 0 ]
