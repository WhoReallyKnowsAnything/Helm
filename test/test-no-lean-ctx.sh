#!/usr/bin/env bash
# A dispatched worker starts and receives its task with no lean-ctx on PATH, not even a stub.
# Uses a private tmux server and a stub claude; no live call.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
ok() { if eval "$2"; then echo "PASS: $1"; pass=$((pass+1)); else echo "FAIL: $1"; fail=$((fail+1)); fi; }

# A short path: a tmux socket path has a length limit.
T="$(mktemp -d /tmp/nolc.XXXXXX)"
export TMUX_TMPDIR="$T/tmx" ORCH_TMUX_SOCKET="nolc-$$"
unset TMUX DISPATCH_CODE_MODE DISPATCH_MODEL DISPATCH_EFFORT DISPATCH_CAP_USD
t() { tmux -L "$ORCH_TMUX_SOCKET" "$@"; }
trap 't kill-server 2>/dev/null; rm -rf "$T"' EXIT
export HOME="$T/home" DISPATCH_READY_TIMEOUT=0 STUB_DIR="$T/got"
mkdir -p "$TMUX_TMPDIR" "$HOME/.claude" "$T/bin" "$STUB_DIR"

# A PATH folder that holds lean-ctx is replaced by a mirror of it without lean-ctx.
clean="$T/bin"; n=0
IFS=: read -r -a dirs <<<"$PATH"
for d in "${dirs[@]}"; do
    if [[ -e "$d/lean-ctx" ]]; then
        n=$((n+1)); m="$T/path$n"; mkdir "$m"
        for f in "$d"/*; do [[ "${f##*/}" == lean-ctx ]] || ln -s "$f" "$m/"; done
        d="$m"
    fi
    clean+=":$d"
done
export PATH="$clean"

# The stub records whether it can see lean-ctx and the first message on its stdin.
cat > "$T/bin/claude" <<'EOF'
#!/bin/bash
[ "${1:-}" = update ] && exit 0
f="$STUB_DIR/$(basename "$PWD")"
command -v lean-ctx > "$f.leanctx"
IFS= read -r line && printf '%s\n' "$line" > "$f.task"
sleep 300
EOF
chmod +x "$T/bin/claude"
ok "lean-ctx is not on PATH" '! command -v lean-ctx >/dev/null'

P="$T/fx"
mkdir -p "$P"; git -C "$P" init -q -b main
git -C "$P" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
export ORCH_PROJECT_ROOT="$P"
# The window runs in the tmux server's environment, so the server starts after PATH is set.
t new-session -d -s fx -n shell "sleep 300"
(cd "$P" && bash "$ROOT/orchestration/lib/dispatch-task.sh" bare "title" >"$T/o" 2>"$T/e"); rc=$?
# The task reaches a headless worker as a line appended to its inbox.
. "$ROOT/orchestration/lib/stream-json.sh"
stream_json_user_line "nolc-task-marker" >> "$P/.claude/sessions/bare/inbox.jsonl"
for ((i=0; i<50; i++)); do [[ -s "$STUB_DIR/bare.task" ]] && break; sleep 0.2; done
ok "dispatch exits 0" '[[ $rc -eq 0 ]]'
ok "the worker started and saw no lean-ctx" '[[ -f "$STUB_DIR/bare.leanctx" && ! -s "$STUB_DIR/bare.leanctx" ]]'
ok "the worker received its task" 'grep -q nolc-task-marker "$STUB_DIR/bare.task" 2>/dev/null'

echo "Results: $pass passed, $fail failed"; [[ $fail -eq 0 ]]
