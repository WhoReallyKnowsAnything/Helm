#!/bin/bash
# orchestration/lib/session-cap.sh
# Cost caps in the project's state database (D-07, D-14, D-20): a nullable
# per-worker cap (sessions.cap_usd) and one project-wide cap (project_cap).
# Source it for the functions; run it as a script to set or clear a cap (see the end).
# Every function reads the database of ${ORCH_PROJECT_ROOT:-.} through
# session_state_db_path, so one call works from the app, dispatch and a hook.
# SQL goes in as a sqlite3 argument, never a heredoc nested in $(...) (bash 3.2).

if ! declare -f session_state_db_path >/dev/null 2>&1; then
    source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/session-state.sh"
fi

# session_cap_valid amount: 0 when amount is a positive number written as
# plain digits with at most two decimals (so not 0, -1, 1e3, 1.234, "" or abc).
# shortcut: at most 9 integer digits, raise when a cap that large is real.
session_cap_valid() {
    [[ "$1" =~ ^[0-9]{1,9}(\.[0-9]{1,2})?$ && "$1" =~ [1-9] ]]
}

# _session_cap_db: prints the existing database path. A missing file is an
# error, never a reason for sqlite3 to create an empty one.
_session_cap_db() {
    local db
    db=$(session_state_db_path "${ORCH_PROJECT_ROOT:-.}") || return 1
    if [[ ! -f "$db" ]]; then
        echo "Error: no state database at $db" >&2
        return 1
    fi
    printf '%s' "$db"
}

# session_cap_set_worker label amount: sets sessions.cap_usd and nothing else.
# Fails when the amount or label is bad, the row does not exist, or the
# database cannot be written.
session_cap_set_worker() {
    local label="$1" amount="$2" db esc changed
    session_cap_valid "$amount" || { echo "Error: invalid cap amount '$amount'" >&2; return 1; }
    _session_files_label_ok "$label" || return 1
    db=$(_session_cap_db) || return 1
    esc=$(session_state_sql_escape "$label")
    if ! changed=$(command sqlite3 -cmd ".timeout 5000" "$db" "UPDATE sessions SET cap_usd = $amount WHERE agent_id = '$esc'; SELECT changes();"); then
        echo "Error: failed to set cap for $label in $db" >&2
        return 1
    fi
    if [[ "$changed" != 1 ]]; then
        echo "Error: no session row for $label, cap not set" >&2
        return 1
    fi
}

# session_cap_get_worker label: prints the cap, nothing when it is null or the row is absent.
session_cap_get_worker() {
    local db esc
    _session_files_label_ok "$1" || return 1
    db=$(_session_cap_db) || return 1
    esc=$(session_state_sql_escape "$1")
    command sqlite3 -cmd ".timeout 5000" "$db" "SELECT cap_usd FROM sessions WHERE agent_id = '$esc';" \
        || { echo "Error: failed to read cap for $1 from $db" >&2; return 1; }
}

# session_cap_set_project amount: writes the one project_cap row (upsert).
session_cap_set_project() {
    local db
    session_cap_valid "$1" || { echo "Error: invalid cap amount '$1'" >&2; return 1; }
    db=$(_session_cap_db) || return 1
    command sqlite3 -cmd ".timeout 5000" "$db" "INSERT OR REPLACE INTO project_cap (id, cap_usd, updated_at) VALUES (1, $1, CURRENT_TIMESTAMP);" \
        || { echo "Error: failed to set the project cap in $db" >&2; return 1; }
}

# session_cap_clear_project: deletes the project_cap row. Succeeds when there is none.
session_cap_clear_project() {
    local db
    db=$(_session_cap_db) || return 1
    command sqlite3 -cmd ".timeout 5000" "$db" "DELETE FROM project_cap WHERE id = 1;" \
        || { echo "Error: failed to clear the project cap in $db" >&2; return 1; }
}

# session_cap_get_project: prints the project cap, nothing when none is set.
session_cap_get_project() {
    local db
    db=$(_session_cap_db) || return 1
    command sqlite3 -cmd ".timeout 5000" "$db" "SELECT cap_usd FROM project_cap WHERE id = 1;" \
        || { echo "Error: failed to read the project cap from $db" >&2; return 1; }
}

# _session_cap_ancestors worker|app: worker is 0 when some ancestor of this
# process is a dispatched worker (launched with the worker prompt). app is 0
# when an ancestor is the Helm app and none is a Claude Code process: a Helm
# terminal runs Claude sessions, so the whole chain is read. Shared with
# --gate-decide in dispatch-task.sh. /bin/ps by absolute path, so a PATH stub
# cannot answer. A process tree that cannot be read answers no.
# shortcut: Claude Code is known by its process name, so one run under another
# name is missed; widen the match if an install shows up that way.
_session_cap_ancestors() {
    local pid=$$ ppid comm args helm=0
    while (( pid > 1 )); do
        read -r ppid comm < <(/bin/ps -o ppid=,comm= -p "$pid") || return 1
        args=$(/bin/ps -o args= -p "$pid")
        case "$1" in
            worker) [[ "$args" == *" --append-system-prompt-file "*/orchestration/prompts/worker-dependency-awareness.md* ]] && return 0 ;;
            app)
                [[ "$comm" == claude || "$comm" == */claude || "$comm" == */claude/versions/* ]] && return 1
                [[ "$comm" == */Helm.app/Contents/MacOS/Helm ]] && helm=1 ;;
        esac
        pid=$ppid
    done
    (( helm ))
}

session_cap_caller_is_worker() { _session_cap_ancestors worker; }
session_cap_caller_is_app() { _session_cap_ancestors app; }

# Script mode: session-cap.sh worker <label> <amount> | project <amount> |
# clear project. The user's own click in the app is the only caller (D-07, D-14): refused for a
# Claude Code session, for any dispatched-worker ancestor, and unless an
# ancestor is the Helm app, exactly like --gate-decide. A refusal prints one
# Error line, exits 1 and writes nothing; bad usage exits 2.
_session_cap_main() {
    local usage="usage: session-cap.sh worker <label> <amount> | project <amount> | clear project"
    refuse() { echo "Error: session-cap refused: $1" >&2; exit 1; }
    # Env markers: a Claude Code session carries these, the app does not. env -u defeats this alone; the ancestry check is the main check.
    [[ -z "${CLAUDECODE:-}" && -z "${CLAUDE_CODE_SESSION_ID:-}" ]] || refuse "the caller is a Claude Code session, only the app may set a cap"
    session_cap_caller_is_worker && refuse "the caller runs inside a dispatched worker, only the app may set a cap"
    session_cap_caller_is_app || refuse "the caller is not the orchestrator-gui app"
    case "${1:-}:$#" in
        worker:3) session_cap_set_worker "$2" "$3" || exit 1 ;;
        project:2) session_cap_set_project "$2" || exit 1 ;;
        clear:2)
            [[ "$2" == project ]] || { echo "$usage" >&2; exit 2; }
            session_cap_clear_project || exit 1 ;;
        *) echo "$usage" >&2; exit 2 ;;
    esac
}
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then _session_cap_main "$@"; fi
