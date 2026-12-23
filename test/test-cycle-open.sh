#!/bin/bash
# test/test-cycle-open.sh
# Pins the dispatch-task.sh --cycle-open exit contract: 0 cycle open, 1 none,
# 2 script error. Runs without Cadence installed: a fixture HOME points at a
# stub config.mjs whose output and exit status come from per-case files.
# DISPATCH=<script> runs it against another script.
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DISPATCH="${DISPATCH:-$SCRIPT_DIR/../orchestration/lib/dispatch-task.sh}"
PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PROJ="$TMP/proj"
FHOME="$TMP/home"
CAD="$TMP/cadence"
mkdir -p "$PROJ" "$FHOME/.claude/plugins" "$CAD/cadence-core/bin"
git -C "$PROJ" init -q -b main
cat > "$CAD/cadence-core/bin/planning.mjs" <<'EOF'
import fs from 'node:fs';
fs.writeFileSync(new URL('../../', import.meta.url).pathname + 'ran', '');
process.stdout.write('{"ok":true,"total":2}');
EOF
cat > "$CAD/cadence-core/bin/config.mjs" <<'EOF'
import fs from 'node:fs';
const d = new URL('../../', import.meta.url).pathname;
fs.writeFileSync(d + 'aran', '');
fs.writeFileSync(d + 'aargv', process.argv.slice(2).join('\n') + '\n');
fs.writeFileSync(d + 'aenv', `${process.env.CADENCE_CONVERT}\n${process.cwd()}\n`);
process.stdout.write(fs.readFileSync(d + 'aout', 'utf8'));
process.exit(Number(fs.readFileSync(d + 'arc', 'utf8')));
EOF
cat > "$FHOME/.claude/plugins/installed_plugins.json" <<EOF
{"plugins":{"cadence@cadence":[{"installPath":"$CAD"}]}}
EOF

# run_case <stub stdout> <stub rc> -> exit status of --cycle-open; clears stub records
run_case() {
    printf '%s' "$1" > "$CAD/aout"
    printf '%s' "$2" > "$CAD/arc"
    rm -f "$CAD/ran" "$CAD/aran" "$CAD/aargv" "$CAD/aenv"
    env -u CADENCE_CONVERT HOME="$FHOME" ORCH_PROJECT_ROOT="$PROJ" bash "$DISPATCH" --cycle-open >/dev/null 2>&1
}
expect() { # <description> <want> <got>
    if [ "$3" = "$2" ]; then pass "$1"; else fail "$1 (want $2, got $3)"; fi
}
OPEN='{"ok":true,"values":{"git.release_branch_name":"release/v1.2"},"source":"repo"}'
NONE='{"ok":true,"values":{"git.release_branch_name":null}}'

mkdir -p "$PROJ/.planning/records"
printf '{"path":"agile"}' > "$PROJ/.planning/records/state.json"

# No cadence.releaseBranch in local git config: the config.mjs fallback decides.
run_case "$OPEN" 0; expect "(a) fallback names a release: exit 0" 0 $?
if [ "$(cat "$CAD/aargv" 2>/dev/null)" = "$(printf 'get\ngit.release_branch_name')" ]; then
    pass "(a) config argv is get git.release_branch_name, no --file"
else
    fail "(a) config argv is get git.release_branch_name, no --file"
fi
if [ "$(cat "$CAD/aenv" 2>/dev/null)" = "$(printf 'off\n%s' "$(cd "$PROJ" && pwd -P)")" ]; then
    pass "(a) config.mjs runs in the project with CADENCE_CONVERT=off"
else
    fail "(a) config.mjs runs in the project with CADENCE_CONVERT=off"
fi
[ ! -e "$CAD/ran" ] && pass "(a) planning.mjs not run" || fail "(a) planning.mjs not run"
run_case "$NONE" 0; expect "(b) neither git config nor a name: exit 1" 1 $?
run_case '{"ok":true,"values":{"git.release_branch_name":7}}' 0; expect "(c) name not a string: exit 1" 1 $?
run_case '{"ok":false,"reason":"unknown-key"}' 1; expect "(d) ok:false, node exit 1: exit 1" 1 $?
run_case "$OPEN" 3; expect "(e) node exit non-zero: exit 1" 1 $?
run_case 'not json at all' 0; expect "(f) non-JSON: exit 1" 1 $?
mv "$CAD/cadence-core/bin/config.mjs" "$TMP/config.bak"
run_case "$OPEN" 0; expect "(g) config.mjs missing: exit 1" 1 $?
mv "$TMP/config.bak" "$CAD/cadence-core/bin/config.mjs"
mv "$FHOME/.claude/plugins/installed_plugins.json" "$TMP/plugins.bak"
run_case "$OPEN" 0; expect "(h) no plugins file: exit 1" 1 $?
mv "$TMP/plugins.bak" "$FHOME/.claude/plugins/installed_plugins.json"

# an extra argument is never run and never reaches the stub
MARK="$TMP/injected"
rm -f "$CAD/aargv"
HOME="$FHOME" ORCH_PROJECT_ROOT="$PROJ" bash "$DISPATCH" --cycle-open "x; touch $MARK" >/dev/null 2>&1
if [ ! -e "$MARK" ] && ! grep -q 'touch' "$CAD/aargv" 2>/dev/null; then
    pass "(i) extra argument is not executed and not passed on"
else
    fail "(i) extra argument is not executed and not passed on"
fi

git -C "$PROJ" config --local cadence.releaseBranch release/v1.2
run_case "$NONE" 0; expect "(j) cadence.releaseBranch set: exit 0" 0 $?
[ ! -e "$CAD/aran" ] && pass "(j) config.mjs not run when git config names the release" || fail "(j) config.mjs not run when git config names the release"

# Not an agile project: exit 1 and no Cadence script runs, even with a release in git config.
printf '{"path":"classic"}' > "$PROJ/.planning/records/state.json"
run_case "$OPEN" 0; expect "(k) other path: exit 1" 1 $?
[ ! -e "$CAD/ran" ] && [ ! -e "$CAD/aran" ] && pass "(k) no Cadence script on another path" || fail "(k) no Cadence script on another path"
rm -f "$PROJ/.planning/records/state.json"
run_case "$OPEN" 0; expect "(l) no state.json: exit 1" 1 $?
[ ! -e "$CAD/ran" ] && [ ! -e "$CAD/aran" ] && pass "(l) no Cadence script without state.json" || fail "(l) no Cadence script without state.json"
rm -rf "$PROJ/.planning"
run_case "$OPEN" 0; expect "(m) no .planning: exit 1" 1 $?

echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
