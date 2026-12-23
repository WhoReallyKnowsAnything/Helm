#!/bin/bash
# orchestration/lib/failure-group.sh
# Usage: failure-group.sh <project root> <worker label> [--table <price table>]
# Phase 7 (D-05, D-14, D-15, D-16): when a worker ends, groups the failure events not yet
# grouped by root cause with ONE cheap headless call, and writes the groups file
# (<root>/.claude/failure-groups.json) through failure-groups.js. Run, not sourced.
#
# Fails open and never holds, notifies or edits anything outside its own files: exits 0 on
# every path, and any step that fails ends the run quietly (one stderr line) with the groups
# file, the cursor and every worker as they were. Order matters: the call's cost line reaches
# the worker's out log BEFORE the groups file is written, so a crash between them loses no spend.
# No `set -e`. The model call is the only paid step, so it comes after the cap gate.

FG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${1-}"
LABEL="${2-}"
TABLE=""
[[ "${3-}" == "--table" ]] && TABLE="${4-}"
CALL_LIMIT=120
LOCK="$ROOT/.claude/failure-groups.lock"
WORK=""
HAVE_LOCK=0

say() { echo "failure-group: $*" >&2; }

cleanup() {
    [[ -n "$WORK" ]] && rm -rf "$WORK"
    [[ "$HAVE_LOCK" == 1 ]] && rm -rf "$LOCK"
}
trap cleanup EXIT
trap 'exit 0' HUP INT TERM

# A lock or reclaim folder this old was left by a run that died (a call ends within CALL_LIMIT).
aged() { [[ -n "$(find "$1" -maxdepth 0 -mmin +5 2>/dev/null)" ]]; }
# Held by a live owner, or by one that may still be between its mkdir and its pid write.
lock_held() {
    local owner
    owner=$(cat "$LOCK/pid" 2>/dev/null)
    if [[ -n "$owner" ]]; then kill -0 "$owner" 2>/dev/null; else ! aged "$LOCK"; fi
}

# mkdir lock with a pid file, reclaimed when its owner is dead (as in sleep-job.sh).
acquire_lock() {
    local took=""
    if ! mkdir "$LOCK" 2>/dev/null; then
        lock_held && return 1
        # One reclaimer at a time: a second one would remove the lock the first had just retaken.
        if ! mkdir "$LOCK.reclaim" 2>/dev/null; then
            aged "$LOCK.reclaim" && rmdir "$LOCK.reclaim" 2>/dev/null # the next run retakes
            return 1
        fi
        lock_held || { rm -rf "$LOCK"; mkdir "$LOCK" 2>/dev/null && took=1; }
        rmdir "$LOCK.reclaim"
        [[ -n "$took" ]] || return 1
    fi
    HAVE_LOCK=1
    echo $$ > "$LOCK/pid"
}

main() {
    local wcap pcap capargs costargs decision call_env v cwd pid dog rc lines outlog

    [[ -n "$ROOT" && -n "$LABEL" && -s "$ROOT/.claude/failure-log.jsonl" ]] || return 0
    acquire_lock || return 0   # a live run holds it: the events wait for the next run
    WORK=$(mktemp -d 2>/dev/null) || { say "no work directory"; return 0; }

    bash "$FG_DIR/revert-scan.sh" "$ROOT" >/dev/null 2>&1

    node "$FG_DIR/failure-groups.js" prepare --root "$ROOT" --work "$WORK"
    rc=$?
    [[ $rc -eq 3 ]] && return 0
    [[ $rc -eq 0 ]] || { say "prepare failed"; return 0; }

    # Cap gate (D-16): a full cap, unreadable cap data or an unparseable check all skip the call.
    export ORCH_PROJECT_ROOT="$ROOT"
    source "$FG_DIR/session-cap.sh" 2>/dev/null || { say "no cap reader"; return 0; }
    wcap=$(session_cap_get_worker "$LABEL" 2>/dev/null) || { say "worker cap unreadable, skipped"; return 0; }
    pcap=$(session_cap_get_project 2>/dev/null) || { say "project cap unreadable, skipped"; return 0; }
    capargs=(--root "$ROOT" --label "$LABEL" --event Recheck)
    [[ -n "$wcap" ]] && capargs+=(--worker-cap "$wcap")
    [[ -n "$pcap" ]] && capargs+=(--project-cap "$pcap")
    [[ -n "$TABLE" ]] && capargs+=(--table "$TABLE")
    decision=$(node "$FG_DIR/cap-check.js" "${capargs[@]}" 2>/dev/null)
    case "$decision" in
        '{"decision":"ok"'*) ;;
        *) say "cap check did not say ok, skipped"; return 0 ;;
    esac

    # The call: a fresh empty directory outside every worktree, a scrubbed environment, no tools,
    # no hooks, no session kept. `exec` makes the watchdog's kill reach claude itself.
    cwd=$(mktemp -d "$WORK/cwd.XXXXXX") || { say "no call directory"; return 0; }
    call_env=()
    for v in HOME PATH USER LOGNAME SHELL TMPDIR LANG LC_ALL; do
        [[ -n "${!v-}" ]] && call_env+=("$v=${!v}")
    done
    # An API key sign-in needs its key. It goes in on fd 3, not on env's command line, which `ps` shows.
    ( cd "$cwd" && exec env -i "${call_env[@]}" /bin/bash -c \
        'IFS= read -r k <&3; exec 3<&-; [ -n "$k" ] && export ANTHROPIC_API_KEY="$k"; unset k; exec claude "$@"' claude \
        -p --model haiku --output-format json --no-session-persistence --safe-mode --tools "" \
        3<<< "${ANTHROPIC_API_KEY-}" < "$WORK/prompt.txt" > "$WORK/result.json" 2>/dev/null ) &
    pid=$!
    ( sleep "$CALL_LIMIT"; kill "$pid" ) >/dev/null 2>&1 </dev/null &
    dog=$!
    wait "$pid"
    rc=$?
    kill "$dog" 2>/dev/null
    wait "$dog" 2>/dev/null
    [[ $rc -eq 0 && -s "$WORK/result.json" ]] || { say "the call failed (exit $rc), nothing grouped"; return 0; }
    node -e 'JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"))' "$WORK/result.json" 2>/dev/null \
        || { say "the call's output is not JSON, nothing grouped"; return 0; }

    # The spend, before the groups. A model the price table lacks gets no line: it would make every
    # later cap check of the worker hold with unpriced-model.
    costargs=(cost --result "$WORK/result.json" --label "$LABEL")
    [[ -n "$TABLE" ]] && costargs+=(--table "$TABLE")
    lines=$(node "$FG_DIR/failure-groups.js" "${costargs[@]}") || say "no cost line for the call"
    outlog=$(session_files_paths "$ROOT" "$LABEL" 2>/dev/null | sed -n 3p)
    if [[ -n "$lines" ]]; then
        if [[ -f "$outlog" ]]; then
            printf '%s\n' "$lines" 2>/dev/null >> "$outlog" || say "could not append the cost line to $outlog"
        else
            say "no out log for $LABEL, the call's cost is not counted"
        fi
    fi

    node "$FG_DIR/failure-groups.js" apply --root "$ROOT" --work "$WORK" --result "$WORK/result.json" >/dev/null \
        || say "the answer was not usable, nothing grouped"
    return 0
}

main
exit 0
