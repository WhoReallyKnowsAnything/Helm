#!/bin/bash
# test/test-launch-new-conversation.sh
# launch-claude.sh --new-conversation (the app's open path): every open starts a
# NEW empty Claude conversation instead of reusing .claude/orchestrator-session-id
# or the live base tmux session (exit 3). Same harness as
# test-launch-gui-resume.sh: PRIVATE tmux server (TMUX_TMPDIR in a scratch dir),
# stub claude first on PATH, scratch HOME, stdin from /dev/null, under a timeout.
# Never the default tmux server, never the real claude.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
LAUNCHER="$REPO_DIR/orchestration/launch-claude.sh"
# shellcheck source=../orchestration/lib/tmux-session.sh
source "$REPO_DIR/orchestration/lib/tmux-session.sh"

REAL_TMUX="$(command -v tmux)" || { echo "SKIP: tmux not installed"; exit 0; }
for tool in perl timeout jq; do
    command -v "$tool" >/dev/null || { echo "SKIP: $tool not installed"; exit 0; }
done

FAILS=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }

SCRATCH="$(mktemp -d /tmp/lnc.XXXXXX)" || exit 1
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
unset HELM_SUPPORT_DIR HELM_NOTION_PROJECTS_DS_ID HELM_NOTION_TASKS_DS_ID
T() { "$REAL_TMUX" "$@"; }
cleanup() { T kill-server 2>/dev/null; rm -rf "$SCRATCH"; }
trap cleanup EXIT

# ---- stubs -----------------------------------------------------------------
cat >"$STUB/claude" <<STUBCLAUDE
#!/bin/bash
if [[ "\${1-}" == update ]]; then exit 0; fi
printf '%s\0' "\$@" >"$CLAUDELOG/.args.\$\$" && mv "$CLAUDELOG/.args.\$\$" "$CLAUDELOG/args.\$\$"
env >"$CLAUDELOG/.env.\$\$" && mv "$CLAUDELOG/.env.\$\$" "$CLAUDELOG/env.\$\$"
sleep 300
STUBCLAUDE
for s in headroom osascript nohup pgrep; do printf '#!/bin/bash\nexit 0\n' >"$STUB/$s"; done
chmod +x "$STUB"/*
export PATH="$STUB:$PATH"

TOOLPATH="$STUB"
for tool in tmux git sqlite3 perl jq; do
    d="$(dirname "$(command -v "$tool")")"
    case ":$TOOLPATH:" in *":$d:"*) ;; *) TOOLPATH="$TOOLPATH:$d" ;; esac
done
TOOLPATH="$TOOLPATH:/usr/bin:/bin"

ENVFILE="$SCRATCH/app.env"
printf 'PATH=%s\nFORK_SECRET=env-file-secret\nTERM=dumb\nHOME=%s\n' "$TOOLPATH" "$HOME" >"$ENVFILE"

# ---- helpers ---------------------------------------------------------------
RC=0
run_launcher() { # args...
    RC=0
    timeout 90 perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' /bin/bash "$LAUNCHER" "$@" </dev/null >"$OUT" 2>"$ERR" || RC=$?
}
last_line() { tail -n 1 "$OUT"; }
sessions() { T ls -F '#{session_name}' 2>/dev/null; }
reset_all() {
    T kill-server 2>/dev/null
    while T ls &>/dev/null; do sleep 0.05; done
    rm -f "$CLAUDELOG"/*
}
mkgit() { # dir
    mkdir -p "$1"
    ( cd "$1" && command git init -q 2>/dev/null && command git -c user.name=t -c user.email=t@t commit -q --allow-empty -m init )
}
stub_count() { compgen -G "$CLAUDELOG/args.*" | wc -l | tr -d ' '; }
wait_stub_count() { # n
    local i
    for ((i = 0; i < 150; i++)); do [[ "$(stub_count)" -ge "$1" ]] && return 0; sleep 0.1; done
    return 1
}
stub_args() { [[ -n "${1-}" && -f "$1" ]] && tr '\0' '\n' <"$1"; return 0; }
stub_session_id() { stub_args "${1-}" | awk '$0 == "--session-id" { getline; print; exit }'; }
stub_has_resume() { stub_args "${1-}" | grep -qx -- '--resume'; }
args_without() { # excluded file: the only other stub argv file
    local f
    for f in "$CLAUDELOG"/args.*; do
        [[ -e "$f" && "$f" != "$1" ]] && { echo "$f"; return 0; }
    done
    return 1
}
pid_gone() { # pid: true when no process, or a zombie
    local st
    st="$(ps -o stat= -p "$1" 2>/dev/null | tr -d ' ')"
    [[ -z "$st" || "$st" == Z* ]]
}
wait_pid_gone() { # pid
    local i
    for ((i = 0; i < 150; i++)); do pid_gone "$1" && return 0; sleep 0.1; done
    return 1
}
transcript() { # folder id text
    local dir
    dir="$HOME/.claude/projects/$(cd "$1" && pwd -P | sed 's/[^A-Za-z0-9]/-/g')"
    mkdir -p "$dir"
    jq -cn --arg t "$3" --arg c "$(cd "$1" && pwd -P)" '
        {type: "user", message: {role: "user", content: $t}, cwd: $c},
        {type: "assistant", message: {role: "assistant", content: [{type: "text", text: ("answer " + $t)}]}}' \
        >"$dir/$2.jsonl"
}
fork_launch_file() { # out-log: where the launcher keeps what a fork of that chat starts with
    echo "$HOME/Library/Application Support/Helm/fork-launch/$(printf '%s' "$1" | /usr/bin/shasum -a 256 | cut -d' ' -f1)"
}
fork_launch_check() { # label folder secret: fork-launch, what a fork of the chat starts with
    local f words mode settings
    f="$(fork_launch_file "$2/.claude/sessions/dashboard/out.jsonl")"
    words="$(tr '\0' '\n' 2>/dev/null <"$f")"
    mode="$(perl -e 'printf "%o", (stat shift)[2] & 0777' "$f" 2>/dev/null)"
    settings="$(grep -A1 -x -- '--settings' <<<"$words" | tail -n 1)"
    if [[ -f "$f" && "$mode" == 600 && ! -e "$2/.claude/sessions/dashboard/fork-launch" ]] \
        && [[ "$(perl -e 'printf "%o", (stat shift)[2] & 0777' "${f%/*}" 2>/dev/null)" == 700 ]] \
        && [[ "$(grep -A1 -x -- '--model' <<<"$words" | tail -n 1)" == 'opus[1m]' ]] \
        && [[ "$(grep -A1 -x -- '--permission-prompt-tool' <<<"$words" | tail -n 1)" == stdio ]] \
        && jq -e '.hooks.SessionStart' >/dev/null 2>&1 <<<"$settings" \
        && grep -qx 'CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1' <<<"$words" && grep -qx claude <<<"$words" \
        && ! grep -qxE -- '--(name|input-format|resume|session-id|verbose|remote-control)' <<<"$words" \
        && ! grep -qF -- "$3" <<<"$words"; then
        pass "$1: fork-launch holds the launch flags, mode 600, no env-file value"
    else
        fail "$1: fork-launch mode=$mode: $(paste -sd' ' - <<<"$words" | head -c 600)"
    fi
}
# the app computes the same name in Swift: WarmUpTests holds the same path and hex
eval "$(sed -n '/^_fork_launch_file()/,/^}/p' "$LAUNCHER")"
got="$(HELM_SUPPORT_DIR=/s _fork_launch_file '/Users/x/Café Project/.claude/sessions/dashboard/out.jsonl' 2>/dev/null)"
[[ "$got" == /s/fork-launch/6481d71c17f35f6d615a0005ca10550d5c71b50d842890b12bc340cce4fd47d7 ]] \
    && pass "fork-launch name is the SHA-256 of the out log path" || fail "fork-launch name: $got"
check_rejected() { # name args...: exit 1, no claude, no session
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

A="aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
ROOT_BASE="$(tmux_base_session_name "$HOME")"
ROOT_OUT="$HOME/.claude/sessions/dashboard/out.jsonl"
ROOT_INBOX="$HOME/.claude/sessions/dashboard/inbox.jsonl"
transcript "$HOME" "$A" "root text"

# ---- Task 1: bad input exits 1, starts nothing -----------------------------
check_rejected "--new-conversation with --resume" --gui-root --new-conversation --resume "$A" --env-file "$ENVFILE"
check_rejected "--new-conversation with --gui-new" --gui-new x --github skip --new-conversation --env-file "$ENVFILE"
check_rejected "--new-conversation with --gui-new and no env-file value" --gui-new x --github skip --new-conversation --env-file
check_rejected "an unknown flag next to --new-conversation" --gui-root --new-conversation --bogus-flag --env-file "$ENVFILE"

# ---- folder first open: a new conversation, stale files reset --------------
reset_all
FIX="$SCRATCH/proj-new"
mkgit "$FIX"
FIX_BASE="$(tmux_base_session_name "$FIX")"
FIX_OUT="$FIX/.claude/sessions/dashboard/out.jsonl"
FIX_INBOX="$FIX/.claude/sessions/dashboard/inbox.jsonl"
TRANSCRIPT_DIR="$HOME/.claude/projects/$(cd "$FIX" && pwd -P | sed 's/[^A-Za-z0-9]/-/g')"
mkdir -p "$FIX/.claude/sessions/dashboard" "$TRANSCRIPT_DIR"
printf 'stale-out\n' >"$FIX_OUT"
printf 'stale-inbox\n' >"$FIX_INBOX"
printf '{"type":"user","message":{"role":"user","content":"old conversation"}}\n' >"$TRANSCRIPT_DIR/$A.jsonl"
printf '%s\n' "$A" >"$FIX/.claude/orchestrator-session-id"
run_launcher --gui-folder "$FIX" --new-conversation --env-file "$ENVFILE"
wait_stub_count 1
if [[ "$RC" -eq 0 && "$(last_line)" == "$FIX_BASE" ]]; then
    pass "first open exits 0, base name last"
else
    fail "first open rc=$RC last='$(last_line)' stderr: $(head -3 "$ERR")"
fi
f1="$(ls "$CLAUDELOG"/args.* 2>/dev/null | head -n 1)"
if [[ "$(stub_count)" == 1 && -n "$f1" ]]; then
    pass "first open starts one stub claude"
else
    fail "first open claudes=$(stub_count)"
fi
uuid1="$(stub_session_id "$f1")"
if [[ "$uuid1" =~ ^[0-9a-f-]{36}$ ]] && ! stub_has_resume "$f1"; then
    pass "first open argv has --session-id $uuid1 and no --resume"
else
    fail "first open argv: $(stub_args "$f1" | tail -n 4 | paste -sd' ' -)"
fi
[[ "$(cat "$FIX/.claude/orchestrator-session-id" 2>/dev/null)" == "$uuid1" ]] \
    && pass "orchestrator-session-id holds the new uuid" \
    || fail "orchestrator-session-id: $(cat "$FIX/.claude/orchestrator-session-id" 2>/dev/null)"
! grep -q stale-out "$FIX_OUT" 2>/dev/null && [[ ! -s "$FIX_OUT" ]] \
    && pass "the out log is truncated" || fail "out log: $(head -c 300 "$FIX_OUT" 2>/dev/null)"
[[ ! -s "$FIX_INBOX" ]] && pass "the inbox is empty" || fail "inbox: $(head -c 300 "$FIX_INBOX")"
# the old conversation was resumed before this fix; its transcript must survive for /resume
[[ -s "$TRANSCRIPT_DIR/$A.jsonl" ]] && pass "the old transcript stays for /resume" || fail "the old transcript was deleted"
fork_launch_check "first open" "$FIX" env-file-secret

# ---- folder second open while the base runs: new conversation, exit 0 ------
T new-window -d -t "=$FIX_BASE" -n w1 'sleep 300'
printf 'stale2-out\n' >"$FIX_OUT"
printf 'stale2-inbox\n' >"$FIX_INBOX"
old_pid="${f1##*/args.}"
rm -f "$(fork_launch_file "$FIX/.claude/sessions/dashboard/out.jsonl")"
run_launcher --gui-folder "$FIX" --new-conversation --env-file "$ENVFILE"
wait_stub_count 2
if [[ "$RC" -eq 0 ]]; then
    pass "second open exits 0, not 3"
else
    fail "second open rc=$RC stderr: $(head -3 "$ERR")"
fi
f2="$(args_without "$f1")"
uuid2="$(stub_session_id "$f2")"
if [[ "$(stub_count)" == 2 && -n "$f2" && "$uuid2" =~ ^[0-9a-f-]{36}$ && "$uuid2" != "$uuid1" ]] && ! stub_has_resume "$f2"; then
    pass "second open starts a new stub claude with a new --session-id and no --resume"
else
    fail "second open claudes=$(stub_count) argv: $(stub_args "$f2" | tail -n 4 | paste -sd' ' -)"
fi
[[ "$(sessions)" == "$FIX_BASE" ]] && pass "the same tmux session is used" || fail "sessions: $(sessions)"
T list-windows -t "=$FIX_BASE" -F '#{window_name}' 2>/dev/null | grep -qx w1 \
    && pass "window w1 keeps running" || fail "window w1 is gone"
wait_pid_gone "$old_pid" && pass "the old claude process is gone" || fail "old claude pid $old_pid still runs: $(ps -o stat= -p "$old_pid")"
[[ ! -s "$FIX_OUT" ]] && pass "the out log is truncated again" || fail "out log: $(head -c 300 "$FIX_OUT")"
[[ ! -s "$FIX_INBOX" ]] && pass "the inbox is empty again" || fail "inbox: $(head -c 300 "$FIX_INBOX")"
[[ "$(cat "$FIX/.claude/orchestrator-session-id" 2>/dev/null)" == "$uuid2" ]] \
    && pass "orchestrator-session-id holds the second uuid" \
    || fail "orchestrator-session-id: $(cat "$FIX/.claude/orchestrator-session-id" 2>/dev/null)"
fork_launch_check "second open" "$FIX" env-file-secret

# ---- stopped base: a new conversation on a fresh session -------------------
T kill-session -t "=$FIX_BASE" 2>/dev/null
for ((i = 0; i < 100; i++)); do T has-session -t "=$FIX_BASE" 2>/dev/null || break; sleep 0.05; done
printf 'stale3-out\n' >"$FIX_OUT"
run_launcher --gui-folder "$FIX" --new-conversation --env-file "$ENVFILE"
wait_stub_count 3
f3="$(ls -t "$CLAUDELOG"/args.* 2>/dev/null | head -n 1)"
uuid3="$(stub_session_id "$f3")"
if [[ "$RC" -eq 0 && "$(stub_count)" == 3 && "$uuid3" =~ ^[0-9a-f-]{36}$ && "$uuid3" != "$uuid2" ]] && ! stub_has_resume "$f3"; then
    pass "a stopped base starts a new --session-id, not the old one"
else
    fail "stopped base rc=$RC claudes=$(stub_count) argv: $(stub_args "$f3" | tail -n 4 | paste -sd' ' -)"
fi
[[ ! -s "$FIX_OUT" ]] && pass "the stale out log is truncated" || fail "out log: $(head -c 300 "$FIX_OUT")"
[[ "$(cat "$FIX/.claude/orchestrator-session-id" 2>/dev/null)" == "$uuid3" ]] \
    && pass "orchestrator-session-id holds the third uuid" \
    || fail "orchestrator-session-id: $(cat "$FIX/.claude/orchestrator-session-id" 2>/dev/null)"

# ---- root: every open is a new conversation --------------------------------
reset_all
mkdir -p "$(dirname "$ROOT_OUT")"
printf 'stale-root\n' >"$ROOT_OUT"
run_launcher --gui-root --new-conversation --env-file "$ENVFILE"
wait_stub_count 1
r1="$(ls "$CLAUDELOG"/args.* 2>/dev/null | head -n 1)"
ruuid1="$(stub_session_id "$r1")"
if [[ "$RC" -eq 0 && "$(last_line)" == "$ROOT_BASE" && "$(stub_count)" == 1 && "$ruuid1" =~ ^[0-9a-f-]{36}$ ]] && ! stub_has_resume "$r1"; then
    pass "root first open exits 0 with a new --session-id"
else
    fail "root first open rc=$RC last='$(last_line)' claudes=$(stub_count) stderr: $(head -3 "$ERR")"
fi
[[ ! -s "$ROOT_OUT" ]] && pass "root out log is truncated" || fail "root out log: $(head -c 300 "$ROOT_OUT")"
printf 'stale-root2\n' >"$ROOT_OUT"
printf 'stale-root-inbox2\n' >"$ROOT_INBOX"
run_launcher --gui-root --new-conversation --env-file "$ENVFILE"
wait_stub_count 2
r2="$(args_without "$r1")"
ruuid2="$(stub_session_id "$r2")"
if [[ "$RC" -eq 0 && "$(stub_count)" == 2 && -n "$r2" && "$ruuid2" =~ ^[0-9a-f-]{36}$ && "$ruuid2" != "$ruuid1" ]] && ! stub_has_resume "$r2"; then
    pass "root second open starts a new stub claude with no --resume"
else
    fail "root second open rc=$RC claudes=$(stub_count) argv: $(stub_args "$r2" | tail -n 4 | paste -sd' ' -)"
fi
[[ ! -s "$ROOT_OUT" ]] && pass "root out log is truncated again" || fail "root out log: $(head -c 300 "$ROOT_OUT")"
[[ ! -s "$ROOT_INBOX" ]] && pass "root inbox is empty" || fail "root inbox: $(head -c 300 "$ROOT_INBOX")"

# ---- default unchanged: without the flag a running base exits 3 ------------
reset_all
DEF="$SCRATCH/proj-default"
mkgit "$DEF"
run_launcher --gui-folder "$DEF" --env-file "$ENVFILE"
wait_stub_count 1
run_launcher --gui-folder "$DEF" --env-file "$ENVFILE"
sleep 0.5
[[ "$RC" -eq 3 && "$(stub_count)" == 1 ]] \
    && pass "folder without --new-conversation: the second open exits 3 and starts nothing" \
    || fail "folder default rc=$RC claudes=$(stub_count)"
reset_all
run_launcher --gui-root --env-file "$ENVFILE"
wait_stub_count 1
run_launcher --gui-root --env-file "$ENVFILE"
sleep 0.5
[[ "$RC" -eq 3 && "$(stub_count)" == 1 ]] \
    && pass "root without --new-conversation: the second open exits 3 and starts nothing" \
    || fail "root default rc=$RC claudes=$(stub_count)"

echo ""
if [[ "$FAILS" -eq 0 ]]; then echo "ALL PASS"; exit 0; fi
echo "$FAILS FAILED"
exit 1
