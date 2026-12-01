#!/bin/bash
# test/test-launch-gui-fork.sh
# launch-claude.sh --gui-root|--gui-folder ... --resume <id> --fork-id <uuid>
# (Phase 1 plan 7): the option checks, the forked claude argv, the out log seed
# carrying the fork id, and the stored folder session id. Same harness as
# test-launch-gui-resume.sh: PRIVATE tmux server, stub claude first on PATH,
# scratch HOME, stdin from /dev/null, under a timeout. Never the real claude.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
LAUNCHER="$REPO_DIR/orchestration/launch-claude.sh"
VERDICTS="$REPO_DIR/Tests/HelmTests/Fixtures/spike-verdicts.json"
# shellcheck source=../orchestration/lib/tmux-session.sh
source "$REPO_DIR/orchestration/lib/tmux-session.sh"

REAL_TMUX="$(command -v tmux)" || { echo "SKIP: tmux not installed"; exit 0; }
for tool in perl timeout jq; do
    command -v "$tool" >/dev/null || { echo "SKIP: $tool not installed"; exit 0; }
done

FAILS=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }

SCRATCH="$(mktemp -d /tmp/lgf.XXXXXX)" || exit 1
SCRATCH="$(cd "$SCRATCH" && pwd -P)"
export TMUX_TMPDIR="$SCRATCH/t"
export TMPDIR="$SCRATCH/tmp"
export HOME="$SCRATCH/home"
STUB="$SCRATCH/stub"
CLAUDELOG="$SCRATCH/claudelog"
OUT="$SCRATCH/out"
ERR="$SCRATCH/err"
mkdir -p "$TMUX_TMPDIR" "$TMPDIR" "$HOME" "$STUB" "$CLAUDELOG"
unset TMUX TMUX_PANE ORCH_PROJECT_ROOT ORCH_TMUX_SOCKET CLAUDE_CONFIG_DIR
T() { "$REAL_TMUX" "$@"; }
cleanup() { T kill-server 2>/dev/null; rm -rf "$SCRATCH"; }
trap cleanup EXIT

cat >"$STUB/claude" <<STUBCLAUDE
#!/bin/bash
if [[ "\${1-}" == update ]]; then exit 0; fi
printf '%s\0' "\$@" >"$CLAUDELOG/.args.\$\$" && mv "$CLAUDELOG/.args.\$\$" "$CLAUDELOG/args.\$\$"
sleep 300
STUBCLAUDE
for s in lean-ctx headroom repowire osascript nohup pgrep; do printf '#!/bin/bash\nexit 0\n' >"$STUB/$s"; done
chmod +x "$STUB"/*
export PATH="$STUB:$PATH"

TOOLPATH="$STUB"
for tool in tmux git sqlite3 perl jq; do
    d="$(dirname "$(command -v "$tool")")"
    case ":$TOOLPATH:" in *":$d:"*) ;; *) TOOLPATH="$TOOLPATH:$d" ;; esac
done
TOOLPATH="$TOOLPATH:/usr/bin:/bin"

ENVFILE="$SCRATCH/app.env"
printf 'PATH=%s\nTERM=dumb\nHOME=%s\n' "$TOOLPATH" "$HOME" >"$ENVFILE"

RC=0
run_launcher() {
    RC=0
    timeout 90 perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' /bin/bash "$LAUNCHER" "$@" </dev/null >"$OUT" 2>"$ERR" || RC=$?
}
sessions() { T ls -F '#{session_name}' 2>/dev/null; }
reset_all() {
    T kill-server 2>/dev/null
    while T ls &>/dev/null; do sleep 0.05; done
    rm -f "$CLAUDELOG"/*
}
mkgit() {
    mkdir -p "$1"
    ( cd "$1" && command git init -q 2>/dev/null && command git -c user.name=t -c user.email=t@t commit -q --allow-empty -m init )
}
fork_args_file() { # parent fork: the stub argv whose last 5 args are the fork form
    local f
    for f in "$CLAUDELOG"/args.*; do
        [[ -e "$f" ]] || continue
        [[ "$(tr '\0' '\n' <"$f" | tail -n 5 | paste -sd' ' -)" == "--resume $1 --fork-session --session-id $2" ]] && { echo "$f"; return 0; }
    done
    return 1
}
wait_args() {
    local i
    for ((i = 0; i < 150; i++)); do fork_args_file "$1" "$2" >/dev/null && return 0; sleep 0.1; done
    return 1
}
stub_count() { compgen -G "$CLAUDELOG/args.*" | wc -l | tr -d ' '; }
transcript() { # folder id text
    local dir
    dir="$HOME/.claude/projects/$(cd "$1" && pwd -P | sed 's/[^A-Za-z0-9]/-/g')"
    mkdir -p "$dir"
    jq -cn --arg t "$3" --arg c "$(cd "$1" && pwd -P)" '
        {type: "user", message: {role: "user", content: $t}, cwd: $c},
        {type: "assistant", message: {role: "assistant", content: [{type: "text", text: ("answer " + $t)}]}}' \
        >"$dir/$2.jsonl"
}

A="aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
F="ffffffff-ffff-ffff-ffff-ffffffffffff"
ROOT_BASE="$(tmux_base_session_name "$HOME")"
ROOT_OUT="$HOME/.claude/sessions/dashboard/out.jsonl"
transcript "$HOME" "$A" "parent text"

# ---- rejected forms exit 1, start nothing ------------------------------------
check_rejected() {
    local name="$1"; shift
    reset_all
    run_launcher "$@"
    sleep 0.3
    if [[ "$RC" -eq 1 && -s "$ERR" && "$(stub_count)" == 0 && -z "$(sessions)" ]]; then
        pass "$name exits 1, no claude, no session"
    else
        fail "$name rc=$RC claudes=$(stub_count) sessions='$(sessions)' stderr: $(head -2 "$ERR")"
    fi
}
check_rejected "--fork-id without --resume" --gui-root --fork-id "$F" --env-file "$ENVFILE"
check_rejected "a fork id with a capital letter" --gui-root --resume "$A" --fork-id "Fffffff-ffff-ffff-ffff-ffffffffffff" --env-file "$ENVFILE"
check_rejected "a fork id equal to the resume id" --gui-root --resume "$A" --fork-id "$A" --env-file "$ENVFILE"
check_rejected "--fork-id with no value" --gui-root --resume "$A" --env-file "$ENVFILE" --fork-id
check_rejected "--fork-id with --gui-new" --gui-new newproj --github skip --resume "$A" --fork-id "$F" --env-file "$ENVFILE"

# ---- root fork -----------------------------------------------------------------
reset_all
run_launcher --gui-root --resume "$A" --fork-id "$F" --env-file "$ENVFILE"
wait_args "$A" "$F"
if [[ "$RC" -eq 0 && "$(tail -n 1 "$OUT")" == "$ROOT_BASE" ]]; then pass "root fork exits 0, base name last"; else fail "root fork rc=$RC stderr: $(head -3 "$ERR")"; fi
if f="$(fork_args_file "$A" "$F")"; then
    pass "stub argv holds the parent id, --fork-session and the fork id"
    tr '\0' '\n' <"$f" | paste -sd' ' - | grep -q -- "--resume $F" \
        && fail "stub argv resumes the fork id" || pass "stub argv never has --resume <fork id>"
    missing=""
    while IFS= read -r flag; do
        tr '\0' '\n' <"$f" | grep -qxF -- "$flag" || missing="$missing $flag"
    done < <(jq -r '.branch.command[] | select(startswith("-"))' "$VERDICTS")
    [[ -z "$missing" ]] && pass "stub argv carries every flag the branch verdict records" || fail "flags missing from stub argv:$missing"
else
    fail "no stub argv with the fork form"
fi
[[ "$(sed -n 1p "$ROOT_OUT" | jq -c '[.type, .subtype, .session_id, .cwd]')" == "[\"system\",\"init\",\"$F\",\"$HOME\"]" ]] \
    && pass "out log starts with an init holding the fork id and the transcript cwd" || fail "first line: $(sed -n 1p "$ROOT_OUT")"
[[ "$(jq -r .session_id "$ROOT_OUT" | sort -u)" == "$F" ]] && pass "every out log line has session_id $F" || fail "session ids: $(jq -r .session_id "$ROOT_OUT" | sort -u | paste -sd' ' -)"
[[ "$(jq -r 'select(.type == "user") | .message.content' "$ROOT_OUT")" == "parent text" ]] \
    && pass "the parent's user text is kept" || fail "user text lost"

# ---- folder fork -----------------------------------------------------------------
reset_all
FIX="$SCRATCH/proj-fork"
mkgit "$FIX"
transcript "$FIX" "$A" "folder parent"
run_launcher --gui-folder "$FIX" --resume "$A" --fork-id "$F" --env-file "$ENVFILE"
wait_args "$A" "$F"
[[ "$RC" -eq 0 ]] && fork_args_file "$A" "$F" >/dev/null && pass "folder fork runs claude with the fork form" \
    || fail "folder fork rc=$RC stderr: $(head -3 "$ERR")"
[[ "$(cat "$FIX/.claude/orchestrator-session-id" 2>/dev/null)" == "$F" ]] && pass "orchestrator-session-id holds the fork id" \
    || fail "orchestrator-session-id: $(cat "$FIX/.claude/orchestrator-session-id" 2>/dev/null)"

echo ""
if [[ "$FAILS" -eq 0 ]]; then echo "ALL PASS"; exit 0; fi
echo "$FAILS FAILED"
exit 1
