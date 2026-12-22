#!/bin/bash
# orchestration/lib/failure-log.sh
# Sourced library: the shell writer of the project's failure log (Phase 7, D-04,
# D-07). One JSON line per failure, appended to <project root>/.claude/failure-log.jsonl.
# The node report tool (report-problem-mcp.js) is the second writer, same line format.
#
# No `set -e` and no output on source: a script that sources this must not die.

declare -f session_state_flatten_message >/dev/null 2>&1 \
    || source "$(dirname "${BASH_SOURCE[0]}")/session-state.sh" 2>/dev/null || true

# _failure_log_json_text text: prints text with backslash and double quote escaped.
_failure_log_json_text() {
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

# failure_log_append root kind detail path worker source [tried]
# Appends one line with keys kind, detail, path (null when blank), worker, time
# (UTC), source, and tried only when it is not blank. detail, path, worker and
# tried are untrusted: flattened to one line, control bytes dropped, cut to 200
# characters. Nothing is written when kind or detail is blank. Never creates
# .claude, never prints, returns 0 on every path: a failure that cannot be
# recorded must not change the script that hit it.
failure_log_append() {
    local root="${1-}" kind="${2-}" detail path worker src tried line time
    detail=$(session_state_flatten_message "${3-}" 2>/dev/null) || detail=""
    path=$(session_state_flatten_message "${4-}" 2>/dev/null) || path=""
    worker=$(session_state_flatten_message "${5-}" 2>/dev/null) || worker=""
    src="${6-}"
    tried=$(session_state_flatten_message "${7-}" 2>/dev/null) || tried=""
    [[ -n "$root" && -n "$kind" && -n "${detail//[[:space:]]/}" ]] || return 0
    time=$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null) || time=""
    line=$(printf '{"kind":"%s","detail":"%s","path":%s,"worker":"%s","time":"%s","source":"%s"' \
        "$(_failure_log_json_text "$kind")" "$(_failure_log_json_text "$detail")" \
        "$([[ -n "$path" ]] && printf '"%s"' "$(_failure_log_json_text "$path")" || printf null)" \
        "$(_failure_log_json_text "$worker")" "$time" "$(_failure_log_json_text "$src")") || return 0
    if [[ -n "${tried//[[:space:]]/}" ]]; then
        line="$line,\"tried\":\"$(_failure_log_json_text "$tried")\""
    fi
    printf '%s}\n' "$line" 2>/dev/null >> "$root/.claude/failure-log.jsonl" || true
    return 0
}

return 0 2>/dev/null || true
