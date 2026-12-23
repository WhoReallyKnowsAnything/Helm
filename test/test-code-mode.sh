#!/usr/bin/env bash
# Code Mode, the default for a worker (DISPATCH_CODE_MODE=0 turns it off): the launch line, the dispatch refusals and resume.
# Usage: bash test/test-code-mode.sh [git-ref]
# The ordinary launch line is also compared byte for byte with that ref's; the ref is d309ba6b
# when none is given. Without an argument and without that commit (the public export) the
# comparison is left out; a ref given by hand that cannot be read fails.
# Uses a private tmux server and a stub claude; no live call.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REF="${1:-}"
if [[ -z "$REF" ]]; then
    if git -C "$ROOT" cat-file -e 'd309ba6b^{commit}' 2>/dev/null; then REF=d309ba6b
    else echo "NOTE: d309ba6b is not in this repository; the launch line is not compared with it"; fi
fi
pass=0; fail=0
ok() { if eval "$2"; then echo "PASS: $1"; pass=$((pass+1)); else echo "FAIL: $1"; fail=$((fail+1)); fi; }

# A short path: a tmux socket path has a length limit.
T="$(mktemp -d /tmp/cmode.XXXXXX)"
export TMUX_TMPDIR="$T/tmx" ORCH_TMUX_SOCKET="cmode-$$"
unset TMUX DISPATCH_CODE_MODE DISPATCH_MODEL DISPATCH_EFFORT DISPATCH_CAP_USD
t() { tmux -L "$ORCH_TMUX_SOCKET" "$@"; }
trap 't kill-server 2>/dev/null; rm -rf "$T"' EXIT
export HOME="$T/home" DISPATCH_READY_TIMEOUT=0 STUB_ARGS_DIR="$T/args"
mkdir -p "$TMUX_TMPDIR" "$HOME/.claude" "$T/bin" "$STUB_ARGS_DIR" "$T/wt" "$T/b" "$T/proj/.claude"
git -C "$T/proj" init -q

# The stub records its arguments NUL-separated, under the name of the folder it runs in.
cat > "$T/bin/claude" <<'EOF'
#!/bin/bash
[ "${1:-}" = update ] && exit 0
f="$STUB_ARGS_DIR/$(basename "$PWD")"
printf '%s\0' "$@" > "$f.tmp" && mv "$f.tmp" "$f"
sleep "${STUB_SLEEP:-0}"
EOF
chmod +x "$T/bin/claude"
export PATH="$T/bin:$PATH"
export ERGO_DIR="$T/ergo" ERGO_HEALTH_URL="file://$T/up"
mkdir -p "$ERGO_DIR"; : > "$T/up"
printf '{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.1:4000","ANTHROPIC_MODEL":"fake.ergo-model"}}\n' > "$ERGO_DIR/claude-settings.json"

# args_of FILE: fill ARGS from a stub record. val FLAG / count FLAG read ARGS.
args_of() { ARGS=(); local a; [[ -f "$1" ]] || return 0; while IFS= read -r -d '' a; do ARGS+=("$a"); done < "$1"; }
val() { local i; for ((i=0; i<${#ARGS[@]}; i++)); do [[ "${ARGS[i]}" == "$1" ]] && { printf '%s' "${ARGS[i+1]}"; return; }; done; }
count() { local a n=0; for a in ${ARGS[@]+"${ARGS[@]}"}; do [[ "$a" == "$1" ]] && n=$((n+1)); done; echo "$n"; }
is_code_mode() { [[ "$(count --settings)" == 1 ]] && val --settings | jq -e '.env.CLAUDE_CODE_EXPERIMENTAL_CODE_MODE == "1"' >/dev/null; }

# --- the launch line, from the real builder ---------------------------------------
# tree SOURCE: put SOURCE's orchestration/ ("" = the working tree) at $T/b, the same path
# every time, because the launch line carries its own folder path.
tree() {
    rm -rf "$T/b/orchestration"
    if [[ -n "$1" ]]; then git -C "$ROOT" archive "$1" orchestration | tar -x -C "$T/b" || return 1
    else cp -R "$ROOT/orchestration" "$T/b/orchestration"; fi
    sed -n '/^_sq_quote() {/,/^}/p;/^_build_launch_cmd() {/,/^}/p' "$T/b/orchestration/lib/dispatch-task.sh" > "$T/b/orchestration/lib/fn.sh"
}
# build CODE_MODE MODEL EFFORT RESUME_ID [bare]: the window command; "bare" leaves out the pipeline.
build() {
    ( . "$T/b/orchestration/lib/fn.sh"; . "$T/b/orchestration/lib/tmux-session.sh"
      [[ -z "${5:-}" ]] || tmux_headless_cmd() { printf '%s' "$3"; }
      PROJECT_ROOT="$T/proj" _build_launch_cmd lbl "$T/wt" "$2" "$3" "$T/in" "$T/out" "$4" dashboard-x "$1" 2>/dev/null )
}

if [[ -n "$REF" ]]; then
    ok "ref $REF: its orchestration/ tree is readable" 'tree "$REF"'
    ref_dispatch="$(build "" 'sonnet[1m]' "" "")"
    ref_resume="$(build "" opus high sid-1)"
    ref_ergo="$(build "" ergo "" "")"
fi
tree ""
off_dispatch="$(build "" 'sonnet[1m]' "" "")"
off_resume="$(build "" opus high sid-1)"
off_ergo="$(build "" ergo "" "")"
if [[ -n "$REF" ]]; then
    ok "ordinary dispatch line is byte for byte that of $REF" '[[ -n "$ref_dispatch" && "$off_dispatch" == "$ref_dispatch" ]]'
    ok "ordinary resume line is byte for byte that of $REF" '[[ -n "$ref_resume" && "$off_resume" == "$ref_resume" ]]'
    ok "ergo line is byte for byte that of $REF" '[[ -n "$ref_ergo" && "$off_ergo" == "$ref_ergo" ]]'
fi
env_line="$(DISPATCH_CODE_MODE=1 build "" 'sonnet[1m]' "" "")"
ok "the builder does not read DISPATCH_CODE_MODE from the environment" '[[ "$env_line" == "$off_dispatch" ]]'

# check_on KIND ORDINARY_LINE MODEL EFFORT RESUME_ID
check_on() {
    local on extra off="$2" # not $2 below: inside ok it is ok's own
    build 1 "$3" "$4" "$5" bare > "$T/bare"
    rm -f "$STUB_ARGS_DIR/wt"; (cd "$T/wt" && bash -c "$(cat "$T/bare")" >/dev/null 2>&1)
    args_of "$STUB_ARGS_DIR/wt"
    ok "$1 with code_mode 1: one --settings argument, Code Mode on" 'is_code_mode'
    on="$(build 1 "$3" "$4" "$5")"
    extra=" --settings '$(val --settings)'"
    ok "$1 with code_mode 1: the ordinary line plus that argument and nothing else" \
        '[[ "$on" == *"$extra"* && "${on%%"$extra"*}${on#*"$extra"}" == "$off" && "$off" != *--settings* ]]'
}
check_on "dispatch line" "$off_dispatch" 'sonnet[1m]' "" ""
check_on "resume line" "$off_resume" opus high sid-1

# --- dispatch-task.sh itself --------------------------------------------------------
P="$T/fx"
mkdir -p "$P"; git -C "$P" init -q -b main
git -C "$P" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
export ORCH_PROJECT_ROOT="$P"
DISPATCH="$ROOT/orchestration/lib/dispatch-task.sh"
DB="$P/.claude/session-state.db"
BASE=fx
# dispatch LABEL [NAME=VALUE...]
dispatch() { local l="$1"; shift; (cd "$P" && env STUB_SLEEP=300 "$@" bash "$DISPATCH" "$l" "title" >"$T/o" 2>"$T/e"); }
# started LABEL: wait up to 10 s for the stub's record, then read it into ARGS.
started() { local i; for ((i=0; i<50; i++)); do [[ -f "$STUB_ARGS_DIR/$1" ]] && break; sleep 0.2; done; args_of "$STUB_ARGS_DIR/$1"; }

dispatch refused DISPATCH_CODE_MODE=yes; rc=$?
ok "DISPATCH_CODE_MODE=yes: exits non-zero, names the variable and 0 as accepted" '[[ $rc -ne 0 && "$(cat "$T/e")" == *"DISPATCH_CODE_MODE '"'yes'"' (expected 0, 1, or unset)"* ]]'
ok "DISPATCH_CODE_MODE=yes: no worktree, branch, window or row" \
    '[[ ! -e "$P/.claude/worktrees/refused" && ! -e "$DB" ]] && ! git -C "$P" show-ref -q refs/heads/session/refused && ! t has-session 2>/dev/null'

# The window runs in the tmux server's environment, so the server starts after the stubs are set.
STUB_SLEEP=300 t new-session -d -s "$BASE" -n shell "sleep 300"
row() { sqlite3 "$DB" "SELECT '[' || COALESCE(code_mode,'') || ']' FROM sessions WHERE agent_id = '$1';"; }
dispatch default; rc=$?
started default
ok "dispatch with no option: Code Mode on, row 1" '[[ $rc -eq 0 && "$(row default)" == "[1]" ]] && is_code_mode'
dispatch empty DISPATCH_CODE_MODE=; rc=$?
started empty
ok "dispatch with an empty value: the same as no option" '[[ $rc -eq 0 && "$(row empty)" == "[1]" ]] && is_code_mode'
dispatch on DISPATCH_CODE_MODE=1; rc=$?
started on
ok "dispatch with DISPATCH_CODE_MODE=1: the same as no option" '[[ $rc -eq 0 && "$(row on)" == "[1]" ]] && is_code_mode'
dispatch plain DISPATCH_CODE_MODE=0; rc=$?
started plain
ok "dispatch with DISPATCH_CODE_MODE=0: an ordinary worker, row empty" \
    '[[ $rc -eq 0 && ${#ARGS[@]} -gt 0 && "$(count --settings)" == 0 && "$(row plain)" == "[]" ]]'
dispatch ergo DISPATCH_MODEL=ergo; rc=$?
started ergo
ok "ergo with no option: only its own --settings, row empty, no Code Mode message" \
    '[[ $rc -eq 0 && "$(count --settings)" == 1 && "$(val --settings)" == "$ERGO_DIR/claude-settings.json" && "$(row ergo)" == "[]" ]] && ! grep -qi "code.mode" "$T/o" "$T/e"'

# --- resume: the choice comes from the worker's row, never from the default ----------
sqlite3 "$DB" "UPDATE sessions SET claude_session_id = 'sid-' || agent_id;"
for l in default plain; do t kill-window -t "=$BASE:=$l" 2>/dev/null; rm -f "$STUB_ARGS_DIR/$l"; done
out="$(cd "$P" && bash "$DISPATCH" --resume 2>&1)"
started default
ok "resume with no option: a row of 1 comes back in Code Mode" '[[ "$(val --resume)" == sid-default ]] && is_code_mode'
started plain
ok "resume with no option: an empty row comes back as an ordinary worker" '[[ "$(val --resume)" == sid-plain && "$(count --settings)" == 0 ]]'

OLD="$T/old"
mkdir -p "$OLD/.claude"; git -C "$OLD" init -q
sqlite3 "$OLD/.claude/session-state.db" "CREATE TABLE sessions (agent_id TEXT PRIMARY KEY, worktree_path TEXT NOT NULL UNIQUE, status TEXT NOT NULL, created_at DATETIME, updated_at DATETIME, pid INTEGER, last_activity_at DATETIME);"
"$ROOT/orchestration/init/init-state-store.sh" "$OLD" >/dev/null 2>&1
ok "a database made without the column gains it" \
    'sqlite3 "$OLD/.claude/session-state.db" "PRAGMA table_info(sessions);" | cut -d"|" -f2 | grep -qx code_mode'

echo "Results: $pass passed, $fail failed"; [[ $fail -eq 0 ]]
