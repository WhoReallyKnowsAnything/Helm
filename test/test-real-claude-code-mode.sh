#!/bin/bash
# test/test-real-claude-code-mode.sh
# Real-claude proof that a worker dispatched with no option runs Code Mode, also after --resume,
# and goes through cc-front (phase 1, plan 2, task 1; phase 2, plan 4, task 1). When a Claude Code update removes Code Mode
# from -p, this is the command that says so (D-07).
# Skips unless ORCH_REAL_CLAUDE=1. Fixture repo, PRIVATE tmux socket, real HOME, sonnet.
# Never touches the default tmux server, never answers a gate hold.
# With a transcript path as $1 it runs only the Code Mode proof on that file (no claude).

set -u
REPL_GONE="Claude Code no longer runs Code Mode under -p"
# Proof of Code Mode is a call made inside REPL (a toolu_cc_ id): an ordinary session can still try REPL, and it fails.
# The whole line is searched, because these calls sit in more than one kind of transcript line.
cc_ids() { jq -r '.. | objects | select(.type == "tool_use") | .id | strings | select(startswith("toolu_cc_"))' "$1" 2>/dev/null | sort -u; }
repl_ids() { jq -r 'select(.type == "assistant") | .message.content[]? | select(.type == "tool_use" and .name == "REPL") | .id' "$1" 2>/dev/null; }

if [ $# -gt 0 ]; then
    command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 2; }
    [ -f "$1" ] || { echo "FAIL: no transcript at $1"; exit 2; }
    [ -n "$(cc_ids "$1")" ] && { echo "PASS: call inside REPL in $1"; exit 0; }
    echo "FAIL: no call inside REPL (toolu_cc_ id) in $1"; exit 1
fi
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
    CLAUDE_CODE_EXPERIMENTAL_CODE_MODE DISPATCH_CODE_MODE

FAILS=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }

SCRATCH="$(mktemp -d /tmp/rcm.XXXXXX)" || exit 1
SOCK="rcm-$$"
export ORCH_TMUX_SOCKET="$SOCK"
unset TMUX
t() { tmux -L "$SOCK" "$@"; }
LABEL="rcm-worker"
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
transcript() { ls "$HOME/.claude/projects"/*/"$(row claude_session_id)".jsonl 2>/dev/null | head -1; }
OFFSET=0
newout() { tail -n +"$((OFFSET + 1))" "$OUT" 2>/dev/null; }
# Not `jq -e`: jq 1.6 exits 4 whenever the last input line matches nothing.
any() { jq -c "$@" 2>/dev/null | grep -q .; }
answered() { newout | any 'select(.type == "result")'; }
last_cost() { newout | jq -r 'select(.type == "result") | .total_cost_usd' 2>/dev/null | tail -1; }
ordinary() { newout | any 'select(.type == "result" and .subtype == "success")'; }
repl_gone() {
    fail "$REPL_GONE"
    if ordinary; then echo "  the worker still answered as an ordinary worker"; else echo "  the worker did NOT answer as an ordinary worker either"; fi
    echo "  transcript: $(transcript)"
    echo "COST: this process total_cost_usd=$(last_cost)"
    exit 1
}
# A REPL call among ids $1 has a result that is not an error (so not a permission denial).
repl_result_ok() {
    local id
    for id in $1; do
        any --arg id "$id" 'select(.type == "user") | .message.content | arrays | .[] | select(.type == "tool_result" and .tool_use_id == $id and .is_error != true)' "$(transcript)" && return 0
    done
    return 1
}
check_auto() { # phase name, REPL ids of that phase
    local modes denied
    modes="$(newout | jq -r 'select(.type == "system" and .subtype == "init") | .permissionMode' 2>/dev/null | sort -u | tr '\n' ' ')"
    denied="$(newout | jq -c 'select(.type == "result") | .permission_denials[]? | select(.tool_name == "REPL")' 2>/dev/null)"
    # A denied call inside a script is shown, not failed: the user's own hooks redirect some tools.
    newout | jq -r 'select(.type == "user") | .message.content | arrays | .[] | select(.type == "tool_result" and .is_error == true and (.tool_use_id | startswith("toolu_cc_"))) | "NOTE: a call inside REPL failed: \(.content | tostring | .[0:200])"' 2>/dev/null
    if [ "$modes" = "auto " ] && [ -z "$denied" ] && repl_result_ok "$2"; then
        pass "$1: permissionMode auto, the REPL call returned a result, no denied REPL call"
    else
        fail "$1: permissionMode '$modes', denials '$(printf '%s' "$denied" | head -c 300)' or no non-error REPL result"
    fi
}
ASK="Use the REPL tool for this: write ONE script that runs \`cat README.md\` and \`git log --oneline\` with the shell tool your hooks allow, and returns both. Then reply with the single word DONE. Do not create, edit or commit anything."

# ---- dispatch -----------------------------------------------------------------
( cd "$FIX" && DISPATCH_MODEL=sonnet bash "$DISPATCH" "$LABEL" "Code Mode live check" ) >"$SCRATCH/dispatch.out" 2>&1 \
    || { fail "dispatch failed: $(head -c 300 "$SCRATCH/dispatch.out")"; exit 1; }
wait_for 60 has_sid || { fail "no claude_session_id on the row within 60s"; exit 1; }
stream_json_user_line "$ASK" >> "$INBOX"
wait_for 180 answered || { fail "no result within 180s after dispatch"; exit 1; }
sleep 2 # transcript flush
FIRST_CC="$(cc_ids "$(transcript)")"
FIRST_REPL="$(repl_ids "$(transcript)")"
[ -n "$FIRST_CC" ] || repl_gone
pass "a call inside REPL after dispatch ($(transcript))"
check_auto "after dispatch" "$FIRST_REPL"
COST1="$(last_cost)"

# ---- end the window, --resume, ask again --------------------------------------
t kill-window -t "=$BASE:$LABEL" 2>/dev/null
gone() { ! t list-windows -t "=$BASE" -F '#{window_name}' 2>/dev/null | grep -qxF "$LABEL"; }
wait_for 10 gone || { fail "window $LABEL did not end"; exit 1; }
sleep 1
OFFSET="$(wc -l <"$OUT" | tr -d ' ')"
( cd "$FIX" && bash "$DISPATCH" --resume ) >"$SCRATCH/resume.out" 2>&1 || { fail "--resume failed: $(head -c 300 "$SCRATCH/resume.out")"; exit 1; }
sleep 3
stream_json_user_line "Again, with a new REPL call. $ASK" >> "$INBOX"
wait_for 180 answered || { fail "no result within 180s after --resume"; exit 1; }
sleep 2
NEW_CC="$(cc_ids "$(transcript)" | grep -vxF "$FIRST_CC")"
NEW_REPL="$(repl_ids "$(transcript)" | grep -vxF "$FIRST_REPL")"
[ -n "$NEW_CC" ] || repl_gone
pass "a new call inside REPL after resume"
check_auto "after resume" "$NEW_REPL"
COST2="$(last_cost)"

# ---- every API request has a 200 row in cc-front's log ------------------------
# cc-front has no request id: match the first line of each requestId by time (the row is
# written when response headers arrive, so later lines of a long reply drift).
jq -r 'select((.path // "" | split("?")[0]) == "/v1/messages" and .status == 200) | .time' \
    "$HOME"/.local/share/cc-front/cc-front-[0-9]*.jsonl >"$SCRATCH/cc-times" 2>/dev/null
jq -r 'select(.type == "assistant" and .requestId != null) | [.requestId, .timestamp] | @tsv' "$(transcript)" \
    | awk '!seen[$1]++' >"$SCRATCH/requests"
TOTAL="$(wc -l <"$SCRATCH/requests" | tr -d ' ')"
UNMATCHED="$(jq -rRn --rawfile times "$SCRATCH/cc-times" '
    def ts: (.[0:19] + "Z" | fromdateiso8601) + ("0." + ((capture("\\.(?<f>[0-9]+)") // {f: "0"}).f) | tonumber);
    ($times | split("\n") | map(select(length > 0) | ts)) as $rows
    | inputs | split("\t") | .[0] as $id | (.[1] | ts) as $at
    | select($rows | any(. - $at | fabs <= 2) | not) | $id' <"$SCRATCH/requests")" || UNMATCHED="jq failed"
if [ "$TOTAL" -gt 0 ] && [ -z "$UNMATCHED" ]; then
    pass "every request matched a 200 /v1/messages row in cc-front ($TOTAL requests)"
else
    fail "cc-front: $TOTAL requests, unmatched: $(printf '%s' "$UNMATCHED" | tr '\n' ' ')"
fi

# ---- the out log keeps the lines Helm reads (D-04) ----------------------------
TOOL_LINES="$(jq -r 'select(.type == "assistant") | .message.content[]? | select(.type == "tool_use") | .id | select(startswith("toolu_cc_"))' "$OUT" 2>/dev/null | wc -l | tr -d ' ')"
RESULTS="$(jq -c 'select(.type == "result")' "$OUT" 2>/dev/null | wc -l | tr -d ' ')"
WITH_USAGE="$(jq -c 'select(.type == "result" and has("modelUsage") and has("model_usage_since_last_result"))' "$OUT" 2>/dev/null | wc -l | tr -d ' ')"
if [ "$TOOL_LINES" -gt 0 ] && [ "$RESULTS" -gt 0 ] && [ "$RESULTS" = "$WITH_USAGE" ]; then
    pass "out log: $TOOL_LINES tool lines with toolu_cc_ ids, $RESULTS result lines all with modelUsage and model_usage_since_last_result"
else
    fail "out log: $TOOL_LINES toolu_cc_ tool lines, $WITH_USAGE of $RESULTS result lines carry both usage fields"
fi
echo "COST: after dispatch total_cost_usd=$COST1, after resume total_cost_usd=$COST2 (cumulative for the session: the run's total)"

[ $FAILS -eq 0 ]
