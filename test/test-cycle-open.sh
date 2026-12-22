#!/bin/bash
# test/test-cycle-open.sh
# Pins the dispatch-task.sh --cycle-open exit contract: 0 cycle open, 1 none,
# 2 script error. Runs without Cadence installed: a fixture HOME points at a
# stub planning.mjs whose output and exit status come from per-case files.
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
const d = new URL('../../', import.meta.url).pathname;
fs.writeFileSync(d + 'ran', '');
fs.appendFileSync(d + 'argv', process.argv.slice(2).join('\n') + '\n');
process.stdout.write(fs.readFileSync(d + 'out', 'utf8'));
process.exit(Number(fs.readFileSync(d + 'rc', 'utf8')));
EOF
cat > "$FHOME/.claude/plugins/installed_plugins.json" <<EOF
{"plugins":{"cadence@cadence":[{"installPath":"$CAD"}]}}
EOF

# run_case <stub stdout> <stub rc> -> exit status of --cycle-open; clears stub records
run_case() {
    printf '%s' "$1" > "$CAD/out"
    printf '%s' "$2" > "$CAD/rc"
    rm -f "$CAD/ran" "$CAD/argv"
    HOME="$FHOME" ORCH_PROJECT_ROOT="$PROJ" bash "$DISPATCH" --cycle-open >/dev/null 2>&1
}
expect() { # <description> <want> <got>
    if [ "$3" = "$2" ]; then pass "$1"; else fail "$1 (want $2, got $3)"; fi
}

mkdir -p "$PROJ/.planning"
run_case '{"ok":true,"total":2}' 0; expect "(a) 2 phases: exit 0" 0 $?
run_case '{"ok":true,"total":0}' 0; expect "(b) 0 phases: exit 1" 1 $?

# (g) argv is exactly: status --dir <project>/.planning
run_case '{"ok":true,"total":2}' 0
if [ "$(cat "$CAD/argv" 2>/dev/null)" = "$(printf 'status\n--dir\n%s' "$PROJ/.planning")" ]; then
    pass "(g) stub argv is status --dir <project>/.planning"
else
    fail "(g) stub argv is status --dir <project>/.planning"
fi
# (g) an extra argument is never run and never reaches the stub
MARK="$TMP/injected"
rm -f "$CAD/argv"
HOME="$FHOME" ORCH_PROJECT_ROOT="$PROJ" bash "$DISPATCH" --cycle-open "x; touch $MARK" >/dev/null 2>&1
if [ ! -e "$MARK" ] && ! grep -q 'touch' "$CAD/argv" 2>/dev/null; then
    pass "(g) extra argument is not executed and not passed on"
else
    fail "(g) extra argument is not executed and not passed on"
fi

run_case '{"ok":false,"reason":"internal"}' 1; expect "(e) ok:false, node exit 1: exit 2" 2 $?
run_case 'not json at all' 0; expect "(f) non-JSON output: exit 2" 2 $?

# (c) no .planning: exit 1 and the stub never runs
rm -rf "$PROJ/.planning"
run_case '{"ok":true,"total":2}' 0; expect "(c) no .planning: exit 1" 1 $?
[ ! -e "$CAD/ran" ] && pass "(c) stub not run without .planning" || fail "(c) stub not run without .planning"

# (d) no plugins file: exit 2
mkdir -p "$PROJ/.planning"
mv "$FHOME/.claude/plugins/installed_plugins.json" "$TMP/plugins.bak"
run_case '{"ok":true,"total":2}' 0; expect "(d) no plugins file: exit 2" 2 $?
mv "$TMP/plugins.bak" "$FHOME/.claude/plugins/installed_plugins.json"

# Agile path (Cadence 5.x): state.json marker; an open release is
# git.release_branch_name from `config.mjs get`, a config.mjs stub driven by
# aout/arc files. agile.mjs is a stub too, only to prove it is never run.
cat > "$CAD/cadence-core/bin/config.mjs" <<'EOF'
import fs from 'node:fs';
const d = new URL('../../', import.meta.url).pathname;
fs.writeFileSync(d + 'aran', '');
fs.appendFileSync(d + 'aargv', process.argv.slice(2).join('\n') + '\n');
process.stdout.write(fs.readFileSync(d + 'aout', 'utf8'));
process.exit(Number(fs.readFileSync(d + 'arc', 'utf8')));
EOF
cat > "$CAD/cadence-core/bin/agile.mjs" <<'EOF'
import fs from 'node:fs';
fs.writeFileSync(new URL('../../', import.meta.url).pathname + 'agile-ran', '');
process.stdout.write('{"ok":true,"step":"build","sprint":1,"warnings":[]}');
EOF
mkdir -p "$PROJ/.planning/records"
printf '{"path":"agile"}' > "$PROJ/.planning/records/state.json"
# agile_case <stub stdout> <stub rc> -> exit status; clears stub records
agile_case() {
    printf '%s' "$1" > "$CAD/aout"
    printf '%s' "$2" > "$CAD/arc"
    rm -f "$CAD/ran" "$CAD/aran" "$CAD/aargv" "$CAD/agile-ran"
    printf '{"ok":true,"total":2}' > "$CAD/out"; printf '0' > "$CAD/rc"
    HOME="$FHOME" ORCH_PROJECT_ROOT="$PROJ" bash "$DISPATCH" --cycle-open >/dev/null 2>&1
}
OPEN='{"ok":true,"values":{"git.release_branch_name":"release/v1.2"},"source":"repo"}'
agile_case "$OPEN" 0; expect "(h) agile release open: exit 0" 0 $?
[ ! -e "$CAD/ran" ] && pass "(h) planning.mjs not run on agile" || fail "(h) planning.mjs not run on agile"
[ ! -e "$CAD/agile-ran" ] && pass "(h) agile.mjs not run on agile" || fail "(h) agile.mjs not run on agile"
if [ "$(cat "$CAD/aargv" 2>/dev/null)" = "$(printf 'get\n--file\n%s\ngit.release_branch_name' "$PROJ/.planning/config.json")" ]; then
    pass "(h) config argv is get --file <project>/.planning/config.json git.release_branch_name"
else
    fail "(h) config argv is get --file <project>/.planning/config.json git.release_branch_name"
fi
agile_case '{"ok":true,"values":{"git.release_branch_name":null}}' 0; expect "(i) agile release null: exit 1" 1 $?
agile_case '{"ok":true,"values":{"git.release_branch_name":7}}' 0; expect "(i2) agile release not a string: exit 1" 1 $?
agile_case '{"ok":false,"reason":"unknown-key"}' 1; expect "(j) agile ok:false, node exit 1: exit 1" 1 $?
agile_case "$OPEN" 3; expect "(j2) agile node exit non-zero: exit 1" 1 $?
agile_case 'not json at all' 0; expect "(k) agile non-JSON: exit 1" 1 $?
mv "$CAD/cadence-core/bin/config.mjs" "$TMP/config.bak"
agile_case "$OPEN" 0; expect "(l) config.mjs missing: exit 1" 1 $?
mv "$TMP/config.bak" "$CAD/cadence-core/bin/config.mjs"
mv "$FHOME/.claude/plugins/installed_plugins.json" "$TMP/plugins.bak"
agile_case "$OPEN" 0; expect "(m) agile no plugins file: exit 1" 1 $?
mv "$TMP/plugins.bak" "$FHOME/.claude/plugins/installed_plugins.json"

# Another path value, or no state.json: old planning.mjs route and old codes
printf '{"path":"classic"}' > "$PROJ/.planning/records/state.json"
run_case '{"ok":true,"total":2}' 0; expect "(n) other path: planning.mjs, exit 0" 0 $?
[ -e "$CAD/ran" ] && pass "(n) planning.mjs ran for other path" || fail "(n) planning.mjs ran for other path"
rm -f "$PROJ/.planning/records/state.json"
run_case '{"ok":true,"total":0}' 0; expect "(o) no state.json, 0 phases: exit 1" 1 $?
run_case 'not json at all' 0; expect "(o) no state.json, non-JSON: exit 2" 2 $?

echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
