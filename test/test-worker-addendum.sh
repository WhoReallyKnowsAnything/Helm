#!/usr/bin/env bash
# Per-model worker addenda (orchestration/prompts/worker-addendum-<family>.md): the files
# only add structure after the shared worker prompt, never a rule of their own.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
ok() { if eval "$2"; then echo "PASS: $1"; pass=$((pass+1)); else echo "FAIL: $1"; fail=$((fail+1)); fi; }

P="$ROOT/orchestration/prompts"
SHARED="$P/worker-dependency-awareness.md"
cap() { case "$1" in sonnet|ergo) echo 1200 ;; *) echo 600 ;; esac; }
BOUNDARY='git push|gh pr create|approv|(^|[^[:alnum:]_])hold|budget|DEPENDENCY-SATISFIED|CADENCE-REQUIRED|mark-done|om-wrap-up'

for f in sonnet opus haiku ergo; do
    a="$P/worker-addendum-$f.md"
    ok "$f: file exists, is non-empty and starts with a heading" '[[ -s "$a" && "$(head -1 "$a")" == "# "* ]]'
    ok "$f: within its size cap" '[[ "$(wc -c < "$a" | tr -d " ")" -le "$(cap "$f")" ]]'
    n="$(grep -c -E '^[0-9]+\. ' "$a")"
    case "$f" in
        sonnet|ergo) ok "$f: holds a numbered procedure (3 or more steps)" '[[ "$n" -ge 3 ]]' ;;
        *)           ok "$f: holds no numbered list" '[[ "$n" -eq 0 ]]' ;;
    esac
    ok "$f: names no boundary word" '! grep -Eiq "$BOUNDARY" "$a"'
    dup=0
    while IFS= read -r line; do
        [[ ${#line} -ge 40 ]] && grep -qxF -- "$line" "$SHARED" && dup=1
    done < "$a"
    ok "$f: repeats no sentence line of the shared worker prompt" '[[ "$dup" -eq 0 ]]'
done
ok "the four addenda differ from each other" '[[ "$(for f in sonnet opus haiku ergo; do cksum < "$P/worker-addendum-$f.md"; done | sort -u | wc -l | tr -d " ")" == 4 ]]'

# --- delivery: what Claude Code would receive on the inline flag ------------------
# The real builder is extracted by name and run against a copy of the tree, a stand-in
# project and an empty HOME; a stub `claude` records its arguments, NUL-separated.
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export HOME="$T/home"; mkdir -p "$HOME/.claude" "$T/proj/.claude" "$T/bin" "$T/wt"
printf 'project rule\n' > "$T/proj/CLAUDE.md"; git -C "$T/proj" init -q
export ERGO_DIR="$T/ergo"; mkdir -p "$ERGO_DIR"
printf '{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.1:4000","ANTHROPIC_MODEL":"fake.ergo-model"}}\n' > "$ERGO_DIR/claude-settings.json"
printf '#!/bin/bash\n[ "$1" = update ] && exit 0\nprintf "%%s\\0" "$@" > "%s/args"\n' "$T" > "$T/bin/claude"
printf '#!/bin/bash\nexit 0\n' > "$T/bin/lean-ctx"; chmod +x "$T/bin/claude" "$T/bin/lean-ctx"
mkdir -p "$T/b" && cp -R "$ROOT/orchestration" "$T/b/orchestration"
sed -n '/^_sq_quote() {/,/^}/p;/^_build_launch_cmd() {/,/^}/p' "$ROOT/orchestration/lib/dispatch-task.sh" > "$T/b/orchestration/lib/fn.sh"
# shellcheck source=/dev/null
. "$ROOT/orchestration/lib/worker-rules.sh"

# launch MODEL ROOT [RESUME_ID]: sets CMD (the built command) and ARGS (what claude received)
launch() {
    CMD="$( . "$T/b/orchestration/lib/fn.sh"; tmux_headless_cmd() { printf '%s' "$3"; }
        PROJECT_ROOT="$2" _build_launch_cmd lbl "$T/wt" "$1" "" "$T/in" "$T/out" "${3:-}" dashboard-x 2>/dev/null )"
    rm -f "$T/args"; ARGS=()
    PATH="$T/bin:$PATH" bash -c "$CMD" >/dev/null 2>&1
    while IFS= read -r -d '' a; do ARGS+=("$a"); done < "$T/args"
}
# val FLAG: the argument after the exact flag (trailing newlines dropped, as $(...) does)
val() { local i; for ((i=0; i<${#ARGS[@]}; i++)); do [[ "${ARGS[i]}" == "$1" ]] && { printf '%s' "${ARGS[i+1]}"; return; }; done; }

NL2=$'\n\n'
for m in sonnet opus haiku ergo 'sonnet[1m]' 'opus[1m]'; do
    launch "$m" "$T/proj"
    fam="${m%\[1m\]}"
    rules="$(cat "$T/proj/.claude/worker-rules.md")"; add="$(cat "$P/worker-addendum-$fam.md")"
    ok "$m: rules text, one blank line, then the $fam addendum" '[[ "$(val --append-system-prompt)" == "$rules$NL2$add" ]]'
    sums="${sums:-}$(cksum < "$T/proj/.claude/worker-rules.md")"$'\n'
done
for m in claude-sonnet-5-5 SONNET ''; do
    launch "$m" "$T/proj"
    rules="$(cat "$T/proj/.claude/worker-rules.md")"
    ok "model '$m': rules text alone, no addendum" '[[ "$(val --append-system-prompt)" == "$rules" && "$(val --append-system-prompt)" != *"worker addendum"* ]]'
done
launch sonnet "$T/proj/CLAUDE.md/x"
ok "legacy launch (rules file not built): the orchestrator-name sentence alone" '[[ "$(val --append-system-prompt)" == "$(orchestrator_name_sentence dashboard-x)" ]]'
launch sonnet "$T/proj"
WF="$T/b/orchestration/prompts/worker-dependency-awareness.md"
ok "the --append-system-prompt-file value is the shared worker prompt" '[[ "$(val --append-system-prompt-file)" == "$WF" ]]'
FILEFLAG="--append-system-prompt-file '$WF'"
ok "the --append-system-prompt-file flag text is unchanged and comes first" '[[ "${CMD%%--append-system-prompt \"*}" == *"$FILEFLAG"* ]]'
ok "four families leave one shared rules file with the same bytes" '[[ "$(ls "$T/proj/.claude" | grep -c "^worker-rules")" == 1 && "$(printf %s "$sums" | sort -u | wc -l | tr -d " ")" == 1 ]]'
launch opus "$T/proj"; fresh="$(val --append-system-prompt)"
launch opus "$T/proj" abc-123_DEF
ok "a resumed launch carries the same addendum as a fresh one" '[[ "$(val --append-system-prompt)" == "$fresh" && "$(val --resume)" == abc-123_DEF ]]'

echo "Results: $pass passed, $fail failed"; [[ $fail -eq 0 ]]
