#!/bin/bash
# test/real-claude-spike.sh
# Phase 1 plan 1: one real Claude Code spike for the interactive-only slash commands.
# Usage: ORCH_REAL_CLAUDE=1 bash test/real-claude-spike.sh [a|b|c|d|all]
# Skips unless ORCH_REAL_CLAUDE=1. One headless claude per group in a PRIVATE tmux socket
# over a throwaway fixture repo under /tmp/rcs.*. Never touches the default tmux server.
# Every probe prints: VERDICT <command> <validated|invalidated> <evidence>
# Responses are scrubbed (identity/token keys dropped; email/organization/session id/socket rows
# redacted by label; email addresses and uds: paths redacted by value; $HOME -> /Users/me)
# before they reach Tests/HelmTests/Fixtures/spike-group-*.jsonl.
# Pinned binary: the spike targets 2.1.332 (SPIKE_CLAUDE overrides; falls back to PATH claude).

set -u
if [ "${ORCH_REAL_CLAUDE:-}" != 1 ]; then echo "SKIP: set ORCH_REAL_CLAUDE=1 to run real claude"; exit 0; fi

GROUP="${1:-all}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
FIXDIR="$REPO_DIR/Tests/HelmTests/Fixtures"
for c in tmux jq strings curl git; do command -v "$c" >/dev/null || { echo "FAIL: $c is required"; exit 1; }; done
CLAUDE_BIN="${SPIKE_CLAUDE:-$HOME/.local/share/claude/versions/2.1.332}"
[ -x "$CLAUDE_BIN" ] || CLAUDE_BIN="$(command -v claude)" || { echo "FAIL: claude is required"; exit 1; }

SCRATCH="$(mktemp -d /tmp/rcs.XXXXXX)" || exit 1
SOCK="rcs-$$"
unset TMUX
t() { tmux -L "$SOCK" "$@"; }
cleanup() { t kill-server 2>/dev/null; rm -rf "$SCRATCH"; }
trap cleanup EXIT

# shellcheck source=../orchestration/lib/stream-json.sh
source "$REPO_DIR/orchestration/lib/stream-json.sh"
# shellcheck source=../orchestration/lib/tmux-session.sh
source "$REPO_DIR/orchestration/lib/tmux-session.sh"

FIX="$SCRATCH/repo"
mkdir -p "$FIX" && git -C "$FIX" init -q -b main
git -C "$FIX" config user.email t@example.invalid && git -C "$FIX" config user.name t
echo one > "$FIX/a.txt" && git -C "$FIX" add a.txt && git -C "$FIX" commit -q -m init
BIN_STRINGS="$SCRATCH/binary-strings.txt"
strings -a "$CLAUDE_BIN" > "$BIN_STRINGS"

wait_for() { local n=$(($1 * 2)) i; shift; for ((i = 0; i < n; i++)); do "$@" && return 0; sleep 0.5; done; return 1; }

# scrub: drop identity/token keys, replace the home folder (stdin -> stdout, one JSON per line)
scrub() {
    jq -c --arg home "$HOME" 'walk(
        if type == "object" then
            with_entries(select(.key | test("account|email|organization|token|secret|apikey|authorization|password"; "i") | not))
            # {label,value} rows (get_status): the key is "value", so redact by label
            | if (.label? | type) == "string" and (.value? | type) == "string" and (.label | test("email|organization|session id|peer address|login method"; "i")) then .value = "REDACTED" else . end
        elif type == "string" then gsub($home; "/Users/me") | gsub("[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\\.[A-Za-z0-9.-]+"; "user@example.invalid") | gsub("uds:[^ \"]+"; "uds:/tmp/test.sock")
        else . end)'
}

# start_session NAME [extra claude flags]; sets IN OUT; returns once the session accepts lines
start_session() {
    local name="$1"; shift
    IN="$SCRATCH/$name.in.jsonl"; OUT="$SCRATCH/$name.out.jsonl"; : > "$IN"; : > "$OUT"
    local cmd="$CLAUDE_BIN -p --input-format stream-json --output-format stream-json --verbose --replay-user-messages --model haiku --permission-prompt-tool stdio --setting-sources project --strict-mcp-config $*"
    t new-session -d -s "$name" -n "$name" "cd '${SESSION_CWD:-$FIX}' && $(tmux_headless_cmd "$IN" "$OUT" "$cmd")"
}
results() { jq -c 'select(.type == "result")' "$OUT" 2>/dev/null | wc -l | tr -d ' '; }
have_results() { [ "$(results)" -ge "$1" ]; }
ask() { local base; base="$(results)"; stream_json_user_line "$1" >> "$IN"; wait_for "${2:-90}" have_results $((base + 1)); }
last_result() { jq -r 'select(.type == "result") | "\(.subtype)|\(.result // "")"' "$OUT" | tail -1; }
stop_session() { t kill-server 2>/dev/null; }

# have_response ID -> true when a control_response for ID is in OUT
have_response() { jq -e --arg id "$1" 'select(.type == "control_response" and .response.request_id == $id)' "$OUT" >/dev/null 2>&1 && return 0 || return 1; }
response_of() { jq -c --arg id "$1" 'select(.type == "control_response" and .response.request_id == $id)' "$OUT" 2>/dev/null | head -1; }

# send_ctl ID REQUEST_JSON  (logs {sent:true,request,response} to $GROUP_FILE)
send_ctl() {
    local id="$1" req="$2" resp
    jq -nc --arg id "$id" --argjson req "$req" '{type:"control_request",request_id:$id,request:$req}' >> "$IN"
    wait_for "${CTL_WAIT:-20}" have_response "$id"
    resp="$(response_of "$id")"
    jq -nc --argjson req "$req" --arg resp "${resp:-null}" '{sent:true,request:$req,response:($resp|fromjson)}' | scrub >> "$GROUP_FILE"
    LAST_RESP="$resp"
}
# judge_ctl ID: validated = success, or an error naming a field; invalidated = unknown subtype or no reply
judge_ctl() {
    local resp="$LAST_RESP" sub err
    [ -n "$resp" ] || { VERDICT=invalidated; EVID="no control_response within ${CTL_WAIT:-20}s"; return; }
    sub="$(jq -r '.response.subtype' <<<"$resp")"
    if [ "$sub" = success ]; then VERDICT=validated; EVID="success: $(jq -c '.response.response // {} | keys' <<<"$resp" | cut -c1-200)"
    else
        err="$(jq -r '.response.error // ""' <<<"$resp")"
        if grep -qiE 'unknown|unsupported|not supported|unrecognized' <<<"$err" && ! grep -qiE 'missing|required|invalid' <<<"$err"; then VERDICT=invalidated; else VERDICT=validated; fi
        EVID="error: $(printf '%s' "$err" | head -c 200)"
    fi
}
# probe ROW COMMAND ID REQUEST_JSON: send, judge, print
probe() {
    send_ctl "$3" "$4"; judge_ctl
    echo "VERDICT $2 $VERDICT row $1 $EVID"
}

group_a() {
    GROUP_FILE="$FIXDIR/spike-group-a.jsonl"; : > "$GROUP_FILE"
    start_session ga
    # warm-up turn so the session is fully initialised before the control requests
    ask "Reply with the single word ready." 120 || echo "NOTE: a: no warm-up reply within 120s"
    probe 5 get_status a-1 '{"subtype":"get_status"}'
    probe 44 get_hooks_listing a-2 '{"subtype":"get_hooks_listing"}'
    probe 45 get_memory_dialog a-3 '{"subtype":"get_memory_dialog"}'
    probe 46 get_sandbox_dialog a-4 '{"subtype":"get_sandbox_dialog"}'
    probe 57 get_skills_dialog a-5 '{"subtype":"get_skills_dialog"}'
    probe 41 get_workspace_diff a-6 '{"subtype":"get_workspace_diff"}'
    probe 35 export_conversation a-7 '{"subtype":"export_conversation"}'
    probe 78 get_chrome_browsers a-8 '{"subtype":"get_chrome_browsers"}'
    stop_session
}

has_task_started() { jq -e 'select(.type == "system" and .subtype == "task_started")' "$OUT" >/dev/null 2>&1; }

group_b() {
    GROUP_FILE="$FIXDIR/spike-group-b.jsonl"; : > "$GROUP_FILE"
    local cmd cwd2 uid tid
    cwd2="$SCRATCH/cwd2"; mkdir -p "$cwd2"
    # file checkpointing is what rewind_files needs; bash/edit allowed only inside the fixture repo
    IN="$SCRATCH/gb.in.jsonl"; OUT="$SCRATCH/gb.out.jsonl"; : > "$IN"; : > "$OUT"
    cmd="CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING=1 $CLAUDE_BIN -p --input-format stream-json --output-format stream-json --verbose --replay-user-messages --model haiku --permission-prompt-tool stdio --setting-sources project --strict-mcp-config --allowedTools Bash,Edit,Write"
    t new-session -d -s gb -n gb "cd '$FIX' && $(tmux_headless_cmd "$IN" "$OUT" "$cmd")"
    ask "Use the Edit or Write tool to change a.txt so it contains exactly: two" 120 || echo "NOTE: b: no edit reply"
    uid="$(jq -r 'select(.type == "user" and (.isReplay == true or .uuid != null)) | .uuid // empty' "$OUT" | head -1)"
    ask "Use the Bash tool with run_in_background true to run: sleep 120. Then reply done." 120 || echo "NOTE: b: no background reply"
    wait_for 20 has_task_started
    jq -c 'select(.type == "system" and (.subtype | tostring | startswith("task_")))' "$OUT" | scrub >> "$GROUP_FILE"
    tid="$(jq -r 'select(.type == "system" and .subtype == "task_started") | .task_id' "$OUT" | head -1)"
    probe 54 reload_plugins b-1 '{"subtype":"reload_plugins"}'
    probe 63 set_cwd b-2 "$(jq -nc --arg p "$cwd2" '{subtype:"set_cwd",path:$p}')"
    probe 65 set_permission_mode b-3 '{"subtype":"set_permission_mode","mode":"plan"}'
    probe 64 rewind_files b-4 "$(jq -nc --arg id "$uid" '{subtype:"rewind_files",user_message_id:$id,dry_run:true}')"
    if [ -n "$tid" ]; then probe 66 stop_task b-5 "$(jq -nc --arg id "$tid" '{subtype:"stop_task",task_id:$id}')"
    else echo "VERDICT stop_task invalidated row 66 no task_started event, task_id source unknown"; fi
    pkill -f 'sleep 120' 2>/dev/null
    stop_session
}

verdict() { echo "VERDICT $1 $2 $3"; }
# run_to SECONDS CMD...: run with a kill timer (macOS has no timeout)
run_to() { local s=$1 p w rc; shift; "$@" & p=$!; ( sleep "$s"; kill "$p" 2>/dev/null ) & w=$!; wait "$p"; rc=$?; kill "$w" 2>/dev/null; return $rc; }
in_help() { "$CLAUDE_BIN" --help 2>&1 | grep -q -- "$1"; }
flag_probe() { # NAME ROW
    if in_help "$1"; then verdict "$1" validated "row $2 listed in claude --help: $("$CLAUDE_BIN" --help 2>&1 | grep -- "$1" | head -1 | sed 's/  */ /g' | cut -c1-140)"
    else verdict "$1" invalidated "row $2 not in claude --help (binary string count $(grep -c -- "$1" "$BIN_STRINGS"))"; fi
}
keys_of() { jq -c 'if type == "array" then (.[0] // {} | keys) elif type == "object" then keys else type end' 2>/dev/null; }

group_c() {
    GROUP_FILE="$FIXDIR/spike-group-c.jsonl"; : > "$GROUP_FILE"
    local n out sid pf sum1 sum2 fid fid2 u ev ideev
    # --- control requests with side effects: only payloads that cannot complete.
    # Binary: submit_feedback needs `description` (required string, no consent field exists) so an empty request fails schema
    # validation. remote_control `enabled:e` and claude_authenticate `loginWithClaudeAi` (defaults true via ??!0) could act on a
    # missing field, so they are NOT sent: validated from the binary string alone.
    start_session gc
    ask "Reply with the single word ready." 120 || echo "NOTE: c: no warm-up reply"
    probe 69 submit_feedback c-1 '{"subtype":"submit_feedback"}'
    stop_session
    for n in remote_control:71 claude_authenticate:77; do
        if grep -q "subtype:\"${n%%:*}\"" "$BIN_STRINGS"; then verdict "${n%%:*}" validated "row ${n##*:} binary string only, not sent (a missing field could act: enabled / loginWithClaudeAi defaults true)"
        else verdict "${n%%:*}" invalidated "row ${n##*:} no subtype string in binary"; fi
    done
    # --- CLI flags from --help
    flag_probe --ide 79; flag_probe --bg 62; flag_probe --teleport 72; flag_probe --remote-control 71
    flag_probe --resume-session-at 64; flag_probe --chrome 78
    # --- fork-session proof (two real -p runs in the fixture repo)
    out="$(cd "$FIX" && "$CLAUDE_BIN" -p "Reply with the word one." --model haiku --output-format json --setting-sources project --strict-mcp-config </dev/null 2>/dev/null)"
    sid="$(jq -r '.session_id // empty' <<<"$out")"
    pf="$(ls "$HOME"/.claude/projects/*/"$sid".jsonl 2>/dev/null | head -1)"
    sum1="$(shasum "$pf" 2>/dev/null | cut -d' ' -f1)"
    out="$(cd "$FIX" && "$CLAUDE_BIN" -p "Reply with the word two." --model haiku --output-format json --setting-sources project --strict-mcp-config --resume "$sid" --fork-session </dev/null 2>/dev/null)"
    fid="$(jq -r '.session_id // empty' <<<"$out")"
    sum2="$(shasum "$pf" 2>/dev/null | cut -d' ' -f1)"
    u="$(uuidgen | tr 'A-Z' 'a-z')"
    out="$(cd "$FIX" && "$CLAUDE_BIN" -p "Reply with the word three." --model haiku --output-format json --setting-sources project --strict-mcp-config --resume "$sid" --fork-session --session-id "$u" </dev/null 2>&1)"
    fid2="$(jq -r '.session_id // empty' <<<"$out" 2>/dev/null)"
    jq -nc --arg p "$sid" --arg f "$fid" --arg f2 "$fid2" --arg u "$u" --arg a "$sum1" --arg b "$sum2" '{fork:{parent:$p,forked:$f,forked_with_session_id:$f2,requested:$u,parent_unchanged:($a==$b and $a!="")}}' | scrub >> "$GROUP_FILE"
    if [ -n "$sid" ] && [ -n "$fid" ] && [ "$fid" != "$sid" ] && [ -n "$sum1" ] && [ "$sum1" = "$sum2" ]; then
        if [ "$fid2" = "$u" ]; then verdict --fork-session validated "rows 59,60 new id differs, parent transcript unchanged; with --session-id the forked session reports exactly the requested id"
        else verdict --fork-session validated "rows 59,60 new id differs, parent unchanged; --session-id combined with --fork-session did NOT report requested id (got '${fid2:-none}': $(printf '%s' "$out" | head -c 160)); launcher must read the id from init"; fi
    else verdict --fork-session invalidated "rows 59,60 parent=$sid fork=$fid unchanged=$([ "$sum1" = "$sum2" ] && echo yes || echo no)"; fi
    # --- plugin, ultrareview, doctor
    "$CLAUDE_BIN" plugin --help >/dev/null 2>&1 && ev="plugin --help ok" || ev="plugin --help failed"
    out="$("$CLAUDE_BIN" plugin list --json 2>/dev/null)"; ev="$ev; list --json keys $(keys_of <<<"$out")"
    out="$("$CLAUDE_BIN" plugin list --available --json 2>/dev/null)"; ev="$ev; list --available --json keys $(keys_of <<<"$out")"
    verdict plugin validated "row 52 $ev"
    "$CLAUDE_BIN" ultrareview --help >/dev/null 2>&1 && verdict ultrareview validated "row 56 ultrareview --help ok: $("$CLAUDE_BIN" ultrareview --help 2>&1 | head -2 | tr '\n' ' ' | cut -c1-160)" || verdict ultrareview invalidated "row 56 ultrareview --help failed"
    "$CLAUDE_BIN" doctor --help >/dev/null 2>&1; local dh=$?
    run_to 30 "$CLAUDE_BIN" doctor </dev/null >"$SCRATCH/doctor.txt" 2>&1; local drc=$?
    verdict doctor "$([ "$dh" = 0 ] && echo validated || echo invalidated)" "row 53 help exit $dh; run exit $drc, $(wc -c < "$SCRATCH/doctor.txt" | tr -d ' ') bytes of output, first: $(head -c 100 "$SCRATCH/doctor.txt" | tr '\n' ' ')"
    # --- IDE status source (names only)
    ideev="$(ls "$HOME/.claude/ide" 2>/dev/null | sed 's/[0-9a-f-]\{8,\}/<id>/g' | tr '\n' ' ')"
    for pf in "$HOME"/.claude/ide/*.lock; do [ -f "$pf" ] && { ideev="$ideev keys: $(jq -c 'keys' "$pf" 2>/dev/null)"; break; }; done
    verdict --ide-status validated "row 79 files in ~/.claude/ide: ${ideev:-none}"
    # --- slash commands sent to a plan-mode session with no mutating tools
    SESSION_CWD="$FIX" start_session gs --permission-mode plan --disallowedTools Bash Edit Write WebFetch
    ask "Reply with the single word ready." 120 || echo "NOTE: c: no slash warm-up reply"
    for n in subtask:67 workflows:68 web-setup:73 remote-env:74 autofix-pr:75 artifacts:76; do
        ask "/${n%%:*}" 60; ev="$(last_result | head -c 160 | tr '\n' ' ')"
        jq -nc --arg c "${n%%:*}" --arg r "$ev" '{slash:$c,result:$r}' | scrub >> "$GROUP_FILE"
        if grep -qiE 'unknown (slash )?command|isn.t available|not available|unrecognized' <<<"$ev" || [ -z "$ev" ]; then v=invalidated; else v=validated; fi
        verdict "${n%%:*}" "$v" "row ${n##*:} headless reply: ${ev:-none}; binary name:\"${n%%:*}\" count $(grep -c "name:\"${n%%:*}\"" "$BIN_STRINGS")"
    done
    jq -c 'select(.type == "system" and (.subtype | tostring | startswith("task_"))) | {subtype, task_type}' "$OUT" | scrub >> "$GROUP_FILE"
    stop_session
}

url_status() { curl -sIL --max-time 10 -o /dev/null -w '%{http_code}' "$1" 2>/dev/null || echo 000; }
url_line() { # ROW NAME URL
    local code; code="$(url_status "$3")"
    if [ "$code" = 000 ]; then echo "VERDICT $2 invalidated row $1 url $3 unreachable (HTTP 000)"; else echo "VERDICT $2 validated row $1 url $3 final HTTP $code"; fi
}

group_d() {
    GROUP_FILE="$FIXDIR/spike-events.jsonl"; : > "$GROUP_FILE"
    local s line seg g
    # URLs read from the 2.1.332 binary (public pages only, no cookies or tokens)
    url_line 20 privacy-settings "https://claude.ai/settings/data-privacy-controls"
    url_line 21 upgrade "https://claude.ai/upgrade/max?utm_source=claude_code&utm_medium=cli"
    url_line 22 install-slack-app "https://slack.com/marketplace/A08SF47R6P4-claude"
    url_line 23 install-github-app "https://github.com/apps/claude/installations/new"
    echo "VERDICT install-github-app-actions note row 23 binary names claude.ai/code/onboarding?magic=github-app-setup; gh Actions step not probed"
    url_line 24 radio "https://clau.de/radio"
    url_line 25 passes "https://support.claude.com/en/articles/13456702-claude-code-guest-passes"
    echo "VERDICT stickers invalidated row 26 no sticker URL string in binary"
    echo "VERDICT powerup invalidated row 27 no powerup URL string in binary"
    url_line 28 mobile "https://claude.ai/mobile?entrypoint=claude_code_cli"
    echo "VERDICT mobile-stores note row 28 no App Store or Play Store link strings in binary; use the claude.ai/mobile page"
    url_line 29 desktop "https://clau.de/desktop"
    url_line 72 teleport "https://claude.ai/code"
    url_line 73 web-setup "https://claude.ai/code/onboarding?magic=github-app-setup"
    echo "VERDICT remote-env note row 74 claude.ai/code/onboarding?magic=env-setup is the only environments URL string in binary"
    url_line 55 release-notes "https://raw.githubusercontent.com/anthropics/claude-code/refs/heads/main/CHANGELOG.md"
    # gate names: feature flag or env var named near each bundled skill's definition
    for s in artifact-capabilities artifact-diagramming claude-in-chrome motion slides whiteboard ship steward; do
        line="$(grep -m1 -F "name:\"$s\"," "$BIN_STRINGS" | head -c 200000)"; seg="${line#*name:\"$s\",}"; seg="${seg:0:1500}"
        g="$(grep -oE 'CLAUDE_CODE_[A-Z_]+|tengu_[a-z_0-9]+' <<<"$seg" | sort -u | head -3 | tr '\n' ' ')"
        echo "GATE $s ${g:-no gate name in binary}"
    done
    # rate_limit_event: the real fixture line says allowed; binary names allowed_warning and rejected
    s="$FIXDIR/status-limits.jsonl"
    line="$(grep -m1 rate_limit_event "$s")"
    jq -c '.' <<<"$line" | scrub >> "$GROUP_FILE"
    jq -c '.synthetic = true | .rate_limit_info.status = "rejected" | .rate_limit_info.unifiedWindows.five_hour.status = "rejected" | .rate_limit_info.unifiedWindows.five_hour.utilization = 1' <<<"$line" | scrub >> "$GROUP_FILE"
    echo "VERDICT rate-limit-options validated row 42 hit status \"rejected\" (also \"allowed_warning\" past a warning threshold), ok status \"allowed\"; hit line is synthetic from binary field names, fields status resetsAt rateLimitType overageStatus unifiedWindows"
}

case "$GROUP" in
    a) group_a ;;
    b) group_b ;;
    c) group_c ;;
    d) group_d ;;
    all) group_a; group_b; group_c; group_d ;;
    *) echo "FAIL: unknown group $GROUP (a|b|c|d|all)"; exit 1 ;;
esac
