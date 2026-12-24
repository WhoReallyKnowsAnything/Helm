#!/usr/bin/env bash
# bench/lib/prompt-hash.sh: every covered byte moves exactly one digest, unmarked text moves none,
# broken markers are refused. Expected digests come from shasum over literal text, never from the script.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
ok() { if eval "$2"; then echo "PASS: $1"; pass=$((pass+1)); else echo "FAIL: $1"; fail=$((fail+1)); fi; }
# shellcheck source=/dev/null
. "$ROOT/test/fixtures/prediction-fixture.sh"

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
H="$ROOT/bench/lib/prompt-hash.sh"
sha() { shasum -a 256 | awk '{print $1}'; }
part() { printf '%s' "$1" | jq -r ".parts[$2].$3"; }

pf_make_root "$T/r"
out="$(bash "$H" --root "$T/r" 2>"$T/err")"; rc=$?
d_orch="$(printf 'orchestrator prompt text\n' | sha)"
d_work="$(printf 'worker prompt text\n' | sha)"
d_disp="$(printf 'dispatch text line one\ndispatch text line two\n' | sha)"
d_rules="$(printf 'rules text a\nrules text b\n' | sha)"
want_hash="$(printf 'orchestrator-prompt %s\nworker-prompt %s\ndispatch-text %s\nworker-rules-text %s\n' "$d_orch" "$d_work" "$d_disp" "$d_rules" | sha)"
ok "exit 0, stderr empty" '[[ $rc -eq 0 && ! -s "$T/err" ]]'
ok "four parts in order" '[[ "$(printf "%s" "$out" | jq -r "[.parts[].name]|join(\",\")")" == "orchestrator-prompt,worker-prompt,dispatch-text,worker-rules-text" ]]'
ok "part digests equal shasum of the literal text" '[[ "$(part "$out" 0 sha256)" == "$d_orch" && "$(part "$out" 1 sha256)" == "$d_work" && "$(part "$out" 2 sha256)" == "$d_disp" && "$(part "$out" 3 sha256)" == "$d_rules" ]]'
ok "promptHash is sha256 of the four name-digest lines" '[[ "$(printf "%s" "$out" | jq -r .promptHash)" == "$want_hash" ]]'
ok "files are root-relative" '[[ "$(part "$out" 1 "files[0]")" == "orchestration/prompts/worker-dependency-awareness.md" ]]'
ok "two runs print identical output" '[[ "$(bash "$H" --root "$T/r")" == "$out" ]]'

# Text outside a marker pair never moves a digest.
pf_make_root "$T/o"; sed 's/echo after/echo after2/' "$T/o/orchestration/lib/dispatch-task.sh" > "$T/x" && mv "$T/x" "$T/o/orchestration/lib/dispatch-task.sh"
out_o="$(bash "$H" --root "$T/o")"
ok "edit outside the pair leaves dispatch-text and promptHash" '[[ "$(part "$out_o" 2 sha256)" == "$d_disp" && "$out_o" == "$out" ]]'

# Text inside a pair moves exactly that part.
pf_make_root "$T/i"; sed 's/line one/line ONE/' "$T/i/orchestration/lib/dispatch-task.sh" > "$T/x" && mv "$T/x" "$T/i/orchestration/lib/dispatch-task.sh"
out_i="$(bash "$H" --root "$T/i")"
ok "edit inside the pair changes dispatch-text and promptHash only" '[[ "$(part "$out_i" 2 sha256)" != "$d_disp" && "$(printf "%s" "$out_i" | jq -r .promptHash)" != "$want_hash" && "$(part "$out_i" 0 sha256)" == "$d_orch" && "$(part "$out_i" 1 sha256)" == "$d_work" && "$(part "$out_i" 3 sha256)" == "$d_rules" ]]'

# worker-*.md joins the worker part; other files do not.
pf_make_root "$T/w"; printf 'extra\n' > "$T/w/orchestration/prompts/worker-extra.md"
out_w="$(bash "$H" --root "$T/w")"
d_work2="$(printf 'worker prompt text\nextra\n' | sha)"
ok "worker-extra.md changes worker-prompt and is listed" '[[ "$(part "$out_w" 1 sha256)" == "$d_work2" && "$(printf "%s" "$out_w" | jq -r ".parts[1].files|join(\",\")")" == "orchestration/prompts/worker-dependency-awareness.md,orchestration/prompts/worker-extra.md" ]]'
printf 'notes\n' > "$T/w/orchestration/prompts/notes.md"
ok "notes.md changes nothing" '[[ "$(bash "$H" --root "$T/w")" == "$out_w" ]]'

# dashboard-*.md joins the orchestrator part, after task-drafting-mode.md.
pf_make_root "$T/d"; printf 'extra\n' > "$T/d/orchestration/prompts/dashboard-extra.md"
out_d="$(bash "$H" --root "$T/d")"
d_orch2="$(printf 'orchestrator prompt text\nextra\n' | sha)"
ok "dashboard-extra.md changes orchestrator-prompt and is listed, other parts unchanged" '[[ "$(part "$out_d" 0 sha256)" == "$d_orch2" && "$(printf "%s" "$out_d" | jq -r ".parts[0].files|join(\",\")")" == "orchestration/prompts/task-drafting-mode.md,orchestration/prompts/dashboard-extra.md" && "$(part "$out_d" 1 sha256)" == "$d_work" && "$(part "$out_d" 2 sha256)" == "$d_disp" && "$(part "$out_d" 3 sha256)" == "$d_rules" ]]'

# Broken markers are refused, never silently dropped from coverage.
refuse() { # name, dispatch-task.sh lines...
    local n="$1"; shift
    pf_make_root "$T/m"; printf '%s\n' "$@" > "$T/m/orchestration/lib/dispatch-task.sh"
    bash "$H" --root "$T/m" >"$T/o1" 2>"$T/e1"; local r=$?
    ok "$n: exit 2 naming dispatch-task.sh, no stdout" '[[ $r -eq 2 && "$(cat "$T/e1")" == *dispatch-task.sh* && ! -s "$T/o1" ]]'
}
refuse "markers removed" 'echo a' 'dispatch text'
refuse "begin without end" 'echo a' '# prompt-text:begin' 'dispatch text'
refuse "end without begin" 'echo a' 'dispatch text' '# prompt-text:end'
refuse "begin inside open pair" '# prompt-text:begin' '# prompt-text:begin' '# prompt-text:end'

# --files form: one part per path, in the order given.
printf 'alpha\n' > "$T/f1"; printf 'beta\n' > "$T/f2"
out_f="$(bash "$H" --files "$T/f2" "$T/f1")"
da="$(printf 'alpha\n' | sha)"; db="$(printf 'beta\n' | sha)"
want_f="$(printf '%s %s\n%s %s\n' "$T/f2" "$db" "$T/f1" "$da" | sha)"
ok "--files: parts in given order, name and files carry the path" '[[ "$(part "$out_f" 0 name)" == "$T/f2" && "$(part "$out_f" 0 "files[0]")" == "$T/f2" && "$(part "$out_f" 0 sha256)" == "$db" && "$(part "$out_f" 1 sha256)" == "$da" ]]'
ok "--files: promptHash rebuilt by hand" '[[ "$(printf "%s" "$out_f" | jq -r .promptHash)" == "$want_f" ]]'
bash "$H" --files "$T/nope" >/dev/null 2>&1; r1=$?
bash "$H" --files >/dev/null 2>&1; r2=$?
ok "--files: unreadable path and no path both exit 2" '[[ $r1 -eq 2 && $r2 -eq 2 ]]'
# Real tree: the shipped sentences sit inside the marked regions and move their own part.
# Edits are made on copies (sed to a new file, then rename: never sed -i, so macOS and Linux agree).
R="$T/real"; mkdir -p "$R/orchestration/prompts" "$R/orchestration/lib"
cp "$ROOT"/orchestration/prompts/*.md "$R/orchestration/prompts/"
cp "$ROOT/orchestration/lib/dispatch-task.sh" "$ROOT/orchestration/lib/worker-rules.sh" "$R/orchestration/lib/"
real_out="$(bash "$H" --root "$R" 2>/dev/null)"; rc=$?
ok "real tree: repo hashes, four parts in order, worker-dependency-awareness.md in worker-prompt" '[[ $rc -eq 0 && "$(printf "%s" "$real_out" | jq -r "[.parts[].name]|join(\",\")")" == "orchestrator-prompt,worker-prompt,dispatch-text,worker-rules-text" && "$(printf "%s" "$real_out" | jq -r ".parts[1].files|index(\"orchestration/prompts/worker-dependency-awareness.md\")!=null")" == true ]]'
# edit_moved FILE FROM TO: reword FROM in a fresh copy of the tree, print the names of the parts whose digest moved.
edit_moved() {
    rm -rf "$T/e"; cp -R "$R" "$T/e"
    sed "s|$2|$3|" "$T/e/orchestration/lib/$1" > "$T/e/new" && mv "$T/e/new" "$T/e/orchestration/lib/$1"
    cmp -s "$R/orchestration/lib/$1" "$T/e/orchestration/lib/$1" && { echo "sed changed nothing"; return; }
    bash "$H" --root "$T/e" 2>/dev/null | jq -r --argjson a "$(printf '%s' "$real_out" | jq -c '[.parts[].sha256]')" '[.parts|to_entries[]|select(.value.sha256!=$a[.key])|.value.name]|join(",")'
}
ok "real tree: orchestrator-name sentence moves worker-rules-text only" '[[ "$(edit_moved worker-rules.sh "Use exactly this name" "Use precisely this name")" == "worker-rules-text" ]]'
ok "real tree: Codebase and user instructions sentence moves worker-rules-text only" '[[ "$(edit_moved worker-rules.sh "Codebase and user instructions" "Codebase and user directions")" == "worker-rules-text" ]]'
ok "real tree: Contents of header moves worker-rules-text only" '[[ "$(edit_moved worker-rules.sh "Contents of %s (%s):" "Contents of %s [%s]:")" == "worker-rules-text" ]]'
ok "real tree: comment outside any pair moves no digest" '[[ -z "$(edit_moved worker-rules.sh "builds the rules text" "builds the rule text")" ]]'


# bash rewrites LINES/COLUMNS from the terminal size (checkwinsize), so a script that keeps its own data in
# LINES hashes differently in a real terminal. Run once plain and once in a sized pty: the hash must match.
printf 'stty rows 40 cols 100\nbash "%s" --root "%s"\n' "$H" "$ROOT" > "$T/pty.sh"
pty_hash="$(script -q /dev/null bash "$T/pty.sh" 2>/dev/null | tr -d '\r' | grep -o '[0-9a-f]\{64\}' | head -1)"
plain_hash="$(bash "$H" --root "$ROOT" | jq -r .promptHash)"
ok "promptHash is the same in a sized pty as without one" '[[ -n "$pty_hash" && "$pty_hash" == "$plain_hash" ]]'

echo "Results: $pass passed, $fail failed"; [[ $fail -eq 0 ]]
