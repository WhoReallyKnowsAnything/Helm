#!/usr/bin/env bash
# Worker rules go to the system prompt (worker-rules.sh, dispatch-task.sh _build_launch_cmd).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
ok() { if eval "$2"; then echo "PASS: $1"; pass=$((pass+1)); else echo "FAIL: $1"; fail=$((fail+1)); fi; }

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export HOME="$T/home"; mkdir -p "$HOME/.claude/rules/sub" "$T/proj/.claude"
printf 'global rule\n@IMP.md\n' > "$HOME/.claude/CLAUDE.md"
printf 'imported rule\n' > "$HOME/.claude/IMP.md"
printf 'b rule\n' > "$HOME/.claude/rules/sub/b.md"
printf 'a rule\n' > "$HOME/.claude/rules/a.md"
printf 'project rule\n' > "$T/proj/CLAUDE.md"
git -C "$T/proj" init -q
slug="$(printf '%s' "$T/proj" | sed 's/[^A-Za-z0-9]/-/g')"
mkdir -p "$HOME/.claude/projects/$slug/memory"; printf -- '- memory line\n' > "$HOME/.claude/projects/$slug/memory/MEMORY.md"

# shellcheck source=/dev/null
. "$ROOT/orchestration/lib/worker-rules.sh"
f1="$(worker_rules_file "$T/proj" dashboard-x)"
txt="$(cat "$f1")"
ok "file lands in the project .claude dir" '[[ "$f1" == "$T/proj/.claude/worker-rules.md" ]]'
for s in "global rule" "imported rule" "a rule" "b rule" "project rule" "memory line" "dashboard-x"; do
    ok "text holds: $s" '[[ "$txt" == *"$s"* ]]'
done
ok "each source appears once" '[[ "$(grep -c "^imported rule$" "$f1")" == 1 ]]'
ok "rules sorted by path" '[[ "${txt%%a rule*}" != *"b rule"* ]]'
sum1="$(cksum < "$f1")"; f2="$(worker_rules_file "$T/proj" dashboard-x)"
ok "second build gives the same bytes" '[[ "$(cksum < "$f2")" == "$sum1" ]]'
ok "no temp file left behind" '[[ "$(ls "$T/proj/.claude" | grep -v -E "^worker-(rules|memory-index)\.md$" | wc -l | tr -d " ")" == 0 ]]'
ok "unwritable project dir fails (old launch path)" '! worker_rules_file "$T/proj/CLAUDE.md/x" x 2>/dev/null'

# Memory index snapshot: a MEMORY.md edit must not change the rules bytes inside the window
# (each changed byte makes the prompt cache write the whole system prompt again).
snap="$T/proj/.claude/worker-memory-index.md"
mem_f="$HOME/.claude/projects/$slug/memory/MEMORY.md"
ok "memory index snapshot is written" '[[ -s "$snap" ]] && grep -q "memory line" "$snap"'
printf -- '- later memory line\n' >> "$mem_f"
f3="$(worker_rules_file "$T/proj" dashboard-x)"
ok "MEMORY.md edit inside the window keeps the same bytes" '[[ "$(cksum < "$f3")" == "$sum1" ]]'
ok "the new memory line is not in the rules yet" '! grep -q "later memory line" "$f3"'
touch -t 200001010000 "$snap"
f4="$(worker_rules_file "$T/proj" dashboard-x)"
ok "an aged snapshot is refreshed from MEMORY.md" 'grep -q "later memory line" "$f4"'
printf -- '- third memory line\n' >> "$mem_f"
touch -t 200001010000 "$snap"
WORKER_MEMORY_INDEX_MIN=0 worker_rules_file "$T/proj" dashboard-x >/dev/null
ok "the window length is WORKER_MEMORY_INDEX_MIN" 'grep -q "third memory line" "$f4"'
ok "no temp file left by the snapshot" '[[ -z "$(ls "$T/proj/.claude" | grep -v -E "^worker-(rules|memory-index)\.md$")" ]]'

# Path-scoped rule files (frontmatter with paths:) are listed, not included.
printf -- '---\npaths:\n  - "**/*.swift"\n  - "**/Package.swift"\n---\nscoped swift body\n' > "$HOME/.claude/rules/sw.md"
printf -- '---\npaths: "**/.claude/**"\n---\nscoped inline body\n' > "$HOME/.claude/rules/in.md"
printf -- '---\ndescription: x\n---\nunscoped fm body\n' > "$HOME/.claude/rules/fm.md"
printf -- 'intro\n---\npaths:\n  - "x"\n---\nlate body\n' > "$HOME/.claude/rules/late.md"
mkdir -p "$T/proj/.claude/rules"; printf -- '---\npaths:\n  - "src/**"\n---\nscoped project body\n' > "$T/proj/.claude/rules/p.md"
p1="$(build_worker_rules_text "$T/proj" dashboard-x)"
for s in "scoped swift body" "scoped inline body" "scoped project body"; do ok "no body: $s" '[[ "$p1" != *"$s"* ]]'; done
for s in "- $HOME/.claude/rules/sw.md: **/*.swift, **/Package.swift" "- $HOME/.claude/rules/in.md: **/.claude/**" "- $T/proj/.claude/rules/p.md: src/**" "unscoped fm body" "late body" "a rule"; do
    ok "text holds: $s" '[[ "$p1" == *"$s"* ]]'
done
ok "two builds with scoped rules give the same bytes" '[[ "$p1" == "$(build_worker_rules_text "$T/proj" dashboard-x)" ]]'
rm -rf "$HOME/.claude/rules/"{sw,in,fm,late}.md "$T/proj/.claude/rules"

# Launch order: dispatch builds the command before the worktree exists, so the
# builder must find the project root without git -C "$session_dir".
# LAUNCH_SRC overrides the dispatch-task.sh under test.
_lc_src="${LAUNCH_SRC:-$ROOT/orchestration/lib/dispatch-task.sh}"
eval "$(sed -n '/^_sq_quote() {/,/^}/p;/^_build_launch_cmd() {/,/^}/p' "$_lc_src")"
tmux_headless_cmd() { printf '%s' "claude_cmd=$3"; }
cmd="$(PROJECT_ROOT="$T/proj" _build_launch_cmd lbl "$T/no-such-worktree" haiku "" "$T/in" "$T/out" "" dashboard-x 2>"$T/err")"
ok "missing worktree: launch has DISABLE_CLAUDE_MDS" '[[ "$cmd" == *CLAUDE_CODE_DISABLE_CLAUDE_MDS=1* ]]'
ok "missing worktree: launch reads the rules file" '[[ "$cmd" == *"worker-rules.md"* ]]'
# Two labels on one model: the launch command differs only by the label, and the rules file it reads is the same bytes.
cmdA="$(PROJECT_ROOT="$T/proj" _build_launch_cmd label-aaa "$T/no-such-worktree" sonnet "" "$T/in" "$T/out" "" dashboard-x 2>/dev/null)"
sumA="$(cksum < "$T/proj/.claude/worker-rules.md")"
printf -- '- edit between launches\n' >> "$mem_f"
cmdB="$(PROJECT_ROOT="$T/proj" _build_launch_cmd label-bbb "$T/no-such-worktree" sonnet "" "$T/in" "$T/out" "" dashboard-x 2>/dev/null)"
ok "two labels, same model: same launch command bar the label" '[[ "${cmdA//label-aaa/L}" == "${cmdB//label-bbb/L}" ]]'
ok "two labels, same model: same rules bytes despite a MEMORY.md edit" '[[ "$(cksum < "$T/proj/.claude/worker-rules.md")" == "$sumA" ]]'
cmd2="$(PROJECT_ROOT="$T/proj/CLAUDE.md/x" _build_launch_cmd lbl "$T/no-such-worktree" haiku "" "$T/in" "$T/out" "" dashboard-x 2>"$T/err")"
ok "failed rules build: old launch" '[[ "$cmd2" != *CLAUDE_CODE_DISABLE_CLAUDE_MDS* ]]'
ok "failed rules build: one stderr line" '[[ "$(wc -l < "$T/err" | tr -d " ")" == 1 ]]'
ok "failed rules build: old launch still names the orchestrator" '[[ "$cmd2" == *"Your orchestrator session name in the peer roster is: dashboard-x. Use exactly"* ]]'
ok "orchestrator-name sentence is written once under orchestration/" '[[ "$(grep -rF "Your orchestrator session name in the peer roster" "$ROOT/orchestration" | wc -l | tr -d " ")" == 1 ]]'

echo "Results: $pass passed, $fail failed"; [[ $fail -eq 0 ]]
