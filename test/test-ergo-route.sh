#!/usr/bin/env bash
# Opt-in ergo worker model: orchestration/lib/ergo-route.sh and its two hooks in dispatch-task.sh.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
ok() { if eval "$2"; then echo "PASS: $1"; pass=$((pass+1)); else echo "FAIL: $1"; fail=$((fail+1)); fi; }

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export HOME="$T/home"; mkdir -p "$HOME/.claude"
export ERGO_DIR="$T/ergo"; mkdir -p "$ERGO_DIR"
printf '{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.1:4000","ANTHROPIC_MODEL":"fake.ergo-model"}}\n' > "$ERGO_DIR/claude-settings.json"
: > "$T/up"
export ERGO_HEALTH_URL="file://$T/up"
export DISPATCH_READY_TIMEOUT=0
# A dispatch that gets past its refusals must never reach the user's tmux server.
unset TMUX DISPATCH_CODE_MODE
export TMUX_TMPDIR="$T" ORCH_TMUX_SOCKET="ergo-test-$$"
SRC="$ROOT/orchestration/lib/dispatch-task.sh"

# build MODEL: print the worker launch command for MODEL
# The functions are sourced from a copy of the tree: _build_launch_cmd finds its siblings
# from its own file path.
mkdir -p "$T/b" && cp -R "$ROOT/orchestration" "$T/b/orchestration"
sed -n '/^_sq_quote() {/,/^}/p;/^_build_launch_cmd() {/,/^}/p' "$SRC" > "$T/b/orchestration/lib/fn.sh"
build() {
    ( . "$T/b/orchestration/lib/fn.sh"
      tmux_headless_cmd() { printf '%s' "claude_cmd=$3"; }
      PROJECT_ROOT="$T/proj" _build_launch_cmd lbl "$T/no-such-worktree" "$1" "" "$T/in" "$T/out" "" dashboard-x 2>/dev/null )
}
mkdir -p "$T/proj/.claude"; git -C "$T/proj" init -q

ergo_cmd="$(build ergo)"
want="--settings '$ERGO_DIR/claude-settings.json'"
ok "ergo launch passes --settings with the helm-ergo file" '[[ "$ergo_cmd" == *"$want"* ]]'
want="--model 'fake.ergo-model'"
ok "ergo launch takes the model id from the settings file" '[[ "$ergo_cmd" == *"$want"* ]]'
ok "ergo launch has no Headroom base URL" '[[ "$ergo_cmd" != *127.0.0.1:8787* ]]'
sonnet_cmd="$(build 'sonnet[1m]')"
ok "sonnet launch: no --settings" '[[ "$sonnet_cmd" != *--settings* ]]'
want="--model 'sonnet[1m]'"
ok "sonnet launch: --model sonnet[1m]" '[[ "$sonnet_cmd" == *"$want"* ]]'

# dispatch fixture
mkrepo() { rm -rf "$1"; mkdir -p "$1"; git -C "$1" init -q; git -C "$1" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init; }
mkrepo "$T/fx"
dispatch() { ( cd "$T/fx" && ORCH_PROJECT_ROOT="$T/fx" DISPATCH_MODEL="$1" bash "${2:-$SRC}" "lbl-$1" "title" ); }

ERGO_HEALTH_URL="http://127.0.0.1:1/x" dispatch ergo >"$T/o" 2>"$T/e"; rc=$?
ok "proxy down: dispatch exits 1" '[[ $rc -eq 1 ]]'
ok "proxy down: one clear stderr line" '[[ "$(wc -l < "$T/e" | tr -d " ")" == 1 && "$(cat "$T/e")" == *"ergo proxy is not running"* ]]'
ok "proxy down: no worktree started" '[[ ! -d "$T/fx/.claude/worktrees/lbl-ergo" ]]'

# Code Mode and ergo cannot be combined, whatever the proxy's state
no_trace() { # neither a worktree, a window nor a sessions row for lbl-ergo
    [[ ! -d "$T/fx/.claude/worktrees/lbl-ergo" ]] \
        && ! tmux -L "$ORCH_TMUX_SOCKET" list-windows -a -F '#{window_name}' 2>/dev/null | grep -qx lbl-ergo \
        && [[ ! -e "$T/fx/.claude/session-state.db" || -z "$(sqlite3 "$T/fx/.claude/session-state.db" "SELECT 1 FROM sessions WHERE agent_id = 'lbl-ergo';")" ]]
}
for state in up down; do
    url="file://$T/up"; [[ $state == up ]] || url="http://127.0.0.1:1/x"
    DISPATCH_CODE_MODE=1 ERGO_HEALTH_URL="$url" dispatch ergo >"$T/o" 2>"$T/e"; rc=$?
    ok "code mode with ergo, proxy $state: refused with the Code Mode message, no worktree, window or row" \
        '[[ $rc -eq 1 && "$(cat "$T/e")" == *"DISPATCH_CODE_MODE=1 and DISPATCH_MODEL=ergo cannot be combined"* ]] && no_trace'
done

# ergo-route.sh absent: ergo is an invalid model again
mkdir -p "$T/h" && cp -R "$ROOT/orchestration" "$T/h/orchestration"
rm -f "$T/h/orchestration/lib/ergo-route.sh"
dispatch ergo "$T/h/orchestration/lib/dispatch-task.sh" >"$T/o" 2>"$T/e"; rc=$?
ok "route file absent: ergo is invalid" '[[ $rc -eq 1 && "$(cat "$T/e")" == *"invalid DISPATCH_MODEL"* ]]'
ok "route file absent: no worktree" '[[ ! -d "$T/fx/.claude/worktrees/lbl-ergo" ]]'

echo "Results: $pass passed, $fail failed"; [[ $fail -eq 0 ]]
