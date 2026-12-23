#!/bin/bash
# test/test-cadence-compat-check.sh
# Pins scripts/cadence-compat-check.mjs: exit 0 all touch points found, 1 any miss
# (one MISS line each), 2 bad root / manifest. Needs no Cadence install: a fake
# tree is built from the real manifest (scripts/cadence-touchpoints.txt), run with
# an empty HOME. Also pins that every skill Helm sends is in the manifest.
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$SCRIPT_DIR/.."
CHECK="$REPO/scripts/cadence-compat-check.mjs"
MANIFEST="$REPO/scripts/cadence-touchpoints.txt"
PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
FHOME="$TMP/home"
ROOT="$TMP/cadence"
mkdir -p "$FHOME"

# fake-tree builder: reads the manifest, writes one fake install under argv[3];
# with "break" it applies the four breaks and prints the skill and config key it hit
cat > "$TMP/fake.mjs" <<'EOF'
import fs from 'node:fs';
import path from 'node:path';
const [manifest, root, mode] = process.argv.slice(2);
const put = (rel, text, append) => {
  const f = path.join(root, rel);
  fs.mkdirSync(path.dirname(f), { recursive: true });
  (append ? fs.appendFileSync : fs.writeFileSync)(f, text);
};
const rows = {}, keys = [], skills = [];
let major = '5';
const lines = fs.readFileSync(manifest, 'utf8').split('\n')
  .map((l) => l.replace(/\s+@\s.*$/, '').trim()).filter((l) => l && !l.startsWith('#'));
for (const line of lines) {
  const [kind, ...w] = line.split(/\s+/);
  if (kind === 'major') major = w[0];
  else if (kind === 'skill') { skills.push(w[0]); put(`skills/${w[0]}/SKILL.md`, 'x\n'); }
  else if (kind === 'agent') put(`agents/${w[0]}.md`, 'x\n');
  else if (kind === 'bin') put(`cadence-core/bin/${w[0]}`, '\n');
  else if (kind === 'config') keys.push(w[0]);
  else if (kind === 'text') put(w[0], line.replace(/^text\s+\S+\s+/, '') + '\n', true);
  else if (kind === 'call') {
    const sub = w.slice(1).filter((x) => !x.startsWith('--')).join(' ');
    const row = ((rows[w[0]] ??= {})[sub] ??= {});
    for (const f of w.slice(1).filter((x) => x.startsWith('--'))) row[f] = {};
  }
}
let version = `${major}.9.9`;
if (mode === 'break') {
  fs.rmSync(path.join(root, 'skills', skills[0]), { recursive: true });
  delete rows['agile.mjs'].step['--dir'];
  console.log(`skill ${skills[0]}\nconfig ${keys.shift()}`);
  version = '0.0.0';
}
put('.claude-plugin/plugin.json', JSON.stringify({ version }));
put('cadence-core/bin/lib/arg-contract.mjs', `export const CONTRACTS = ${JSON.stringify(rows)};\n`);
put('cadence-core/config.schema.json', '{\n' + keys.map((k) => `  "${k}": {},`).join('\n') + '\n}\n');
EOF

# run <args...> -> stdout+stderr in $TMP/out, exit status returned; HOME is empty
run() { HOME="$FHOME" node "$CHECK" "$@" > "$TMP/out" 2>&1; }
expect() { # <description> <want> <got>
    if [ "$3" = "$2" ]; then pass "$1"; else fail "$1 (want $2, got $3)"; fi
}

MAJOR=$(awk '$1 == "major" { print $2 }' "$MANIFEST")

# (a) whole fake install, root as argv
node "$TMP/fake.mjs" "$MANIFEST" "$ROOT"
run "$ROOT"; expect "(a) fake install, root argv: exit 0" 0 $?
grep -q "^Cadence $MAJOR.9.9 at $ROOT" "$TMP/out" && pass "(a) prints the version and root" || fail "(a) prints the version and root"
grep -q ', 0 missing$' "$TMP/out" && pass "(a) summary says 0 missing" || fail "(a) summary says 0 missing"

# (b) same root through CADENCE_ROOT
CADENCE_ROOT="$ROOT" run; expect "(b) CADENCE_ROOT: exit 0" 0 $?

# (b2) root from $HOME/.claude/plugins/installed_plugins.json
mkdir -p "$FHOME/.claude/plugins"
printf '{"plugins":{"cadence@cadence":[{"installPath":"%s"}]}}' "$ROOT" > "$FHOME/.claude/plugins/installed_plugins.json"
run; expect "(b2) installed_plugins.json: exit 0" 0 $?
rm -rf "$FHOME/.claude"

# (c) four breaks, each named, exit 1
rm -rf "$ROOT"
BROKEN=$(node "$TMP/fake.mjs" "$MANIFEST" "$ROOT" break)
run "$ROOT"; expect "(c) four breaks: exit 1" 1 $?
SKILL=$(echo "$BROKEN" | sed -n 's/^skill //p')
KEY=$(echo "$BROKEN" | sed -n 's/^config //p')
grep -q "^MISS skill $SKILL" "$TMP/out" && pass "(c) names the deleted skill" || fail "(c) names the deleted skill"
grep -q "^MISS call agile.mjs step --dir" "$TMP/out" && pass "(c) names the dropped flag" || fail "(c) names the dropped flag"
grep -q "^MISS config $KEY" "$TMP/out" && pass "(c) names the removed config key" || fail "(c) names the removed config key"
grep -q "^MISS major $MAJOR" "$TMP/out" && pass "(c) names the version" || fail "(c) names the version"
grep -q ', 4 missing$' "$TMP/out" && pass "(c) summary says 4 missing" || fail "(c) summary says 4 missing"

# (d) bad root: 2, argv, CADENCE_ROOT and nothing at all
run "$TMP/nope"; expect "(d) missing root argv: exit 2" 2 $?
CADENCE_ROOT="$TMP/nope" run; expect "(d) missing CADENCE_ROOT: exit 2" 2 $?
run; expect "(d) no root anywhere: exit 2" 2 $?
mkdir -p "$FHOME/.claude/plugins"
printf '{"plugins":{"cadence@cadence":[{"installPath":5}]}}' > "$FHOME/.claude/plugins/installed_plugins.json"
run; expect "(d) non-string installPath: exit 2" 2 $?
rm -rf "$FHOME/.claude"
rm -rf "$ROOT"; node "$TMP/fake.mjs" "$MANIFEST" "$ROOT"
CADENCE_TOUCHPOINTS="$TMP/nope.txt" run "$ROOT"; expect "(d) unreadable manifest: exit 2" 2 $?
printf 'frobnicate x\n' > "$TMP/bad.txt"
CADENCE_TOUCHPOINTS="$TMP/bad.txt" run "$ROOT"; expect "(d) unknown kind: exit 2" 2 $?

# (e) every skill Helm sends is a manifest line
SENT=$(grep -rhoE 'cadence:cad-[a-z-]+' "$REPO/Sources" "$REPO/orchestration" --exclude-dir=fixtures --exclude-dir=Tests | sed 's/^cadence://' | sort -u)
[ -n "$SENT" ] && pass "(e) found skills sent from Sources and orchestration" || fail "(e) found skills sent from Sources and orchestration"
for s in $SENT; do
    grep -qE "^skill[[:space:]]+$s([[:space:]]|\$)" "$MANIFEST" && pass "(e) $s is in the manifest" || fail "(e) $s is in the manifest"
done

echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
