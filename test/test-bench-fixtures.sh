#!/usr/bin/env bash
# Tests the eval bench's fixture builder (bench/lib/fixture.sh), scorer
# (bench/lib/score.js) and every task listed in bench/tasks.txt. Claude-free:
# no model is ever called. Works in a temp folder under an empty HOME.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
FIXTURE="$ROOT/bench/lib/fixture.sh"
SCORE="$ROOT/bench/lib/score.js"
PASS=0 FAIL=0
pass() { echo "PASS: $1"; PASS=$((PASS + 1)); }
fail() { echo "FAIL: $1"; FAIL=$((FAIL + 1)); }

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export HOME="$T/home"; mkdir -p "$HOME"

# --- fixture builder, on a throwaway task folder ---
TASK="$T/task"; mkdir -p "$TASK/fixture/sub"
echo 'one' > "$TASK/fixture/a.js"; echo 'two' > "$TASK/fixture/sub/b.js"

sha1="$(bash "$FIXTURE" "$TASK" "$T/d1" 2>/dev/null)"
sha2="$(bash "$FIXTURE" "$TASK" "$T/d2" 2>/dev/null)"
if [[ -n "$sha1" && "$sha1" == "$sha2" && "$(git -C "$T/d1" rev-parse HEAD)" == "$sha1" ]]; then
  pass "same task built twice gives one SHA"
else
  fail "same task built twice gives one SHA ('$sha1' vs '$sha2')"
fi

tree="$(git -C "$T/d1" ls-tree -r --name-only HEAD | tr '\n' ' ')"
if [[ "$tree" == "a.js sub/b.js " && "$(git -C "$T/d1" rev-parse --abbrev-ref HEAD)" == "main" ]]; then
  pass "commit holds exactly the fixture files, on main"
else
  fail "commit tree is '$tree'"
fi

meta="$(git -C "$T/d1" log -1 --format='%an|%ae|%ad|%cn|%ce|%cd|%s' --date=iso-strict)"
want='bench|bench@example.invalid|2026-01-01T00:00:00Z|bench|bench@example.invalid|2026-01-01T00:00:00Z|fixture'
if [[ "$meta" == "$want" ]]; then
  pass "author, committer, date and message are pinned"
else
  fail "commit metadata is '$meta'"
fi

refused=0
for bad in .git .claude x.log; do
  BT="$T/bad-$bad"; mkdir -p "$BT/fixture"; echo 1 > "$BT/fixture/a.js"
  if [[ "$bad" == "x.log" ]]; then echo 1 > "$BT/fixture/x.log"; else mkdir "$BT/fixture/$bad"; fi
  bash "$FIXTURE" "$BT" "$T/bad-dest-$bad" >/dev/null 2>&1; rc=$?
  if [[ $rc -ne 0 && ! -e "$T/bad-dest-$bad" ]]; then refused=$((refused + 1)); fi
done
if [[ $refused -eq 3 ]]; then
  pass "fixture holding .git, .claude or a .log is refused, no destination made"
else
  fail "only $refused of 3 forbidden fixtures were refused"
fi

# --- scorer, on throwaway scoring files ---
# score_case NAME: the scoring file body arrives on stdin; prints the scorer's line.
# Runs under a pinned limit so the hang case stays short.
score_case() {
  local name="$1" wt="$T/wt-$1" td="$T/st-$1"
  mkdir -p "$wt" "$td/scoring"
  cat > "$td/scoring/$name.test.js"
  BENCH_SCORE_TIMEOUT_MS=3000 node "$SCORE" "$wt" "$td"
}
HEAD_JS="const test = require('node:test'); const assert = require('node:assert/strict');"

got="$(score_case two-of-three <<EOF
$HEAD_JS
test('a', () => assert.equal(1, 1));
test('b', () => assert.equal(1, 2));
test('c', () => assert.equal(2, 2));
EOF
)"
[[ "$got" == '{"passed":2,"total":3}' ]] && pass "scorer: two of three tests pass gives 2 3" || fail "scorer two-of-three gave '$got'"

got="$(score_case load-fails <<EOF
$HEAD_JS
throw new Error('boom at load');
test('a', () => {});
test('b', () => {});
test('c', () => {});
EOF
)"
[[ "$got" == '{"passed":0,"total":3}' ]] && pass "scorer: file that fails to load gives 0 3" || fail "scorer load-fails gave '$got'"

start=$SECONDS
got="$(score_case "hang-$$" <<EOF
$HEAD_JS
test('first', () => {});
test('hangs', () => { while (true) {} });
EOF
)"
took=$((SECONDS - start))
left="$(ps -axo args= | grep -F "hang-$$.test.js" | grep -vc grep)"
if [[ "$got" == '{"passed":1,"total":2}' && $took -lt 20 && "$left" -eq 0 ]]; then
  pass "scorer: hung test gives 1 2 within limit, no process left"
else
  fail "scorer hang gave '$got' in ${took}s, $left matching processes"
fi

SLEEP_N="$((900000 + $$ % 90000)).5"
got="$(score_case grandchild <<EOF
$HEAD_JS
const { spawn } = require('node:child_process');
test('spawns', () => { spawn('sleep', ['$SLEEP_N'], { stdio: 'ignore' }); });
EOF
)"
left="$(ps -axo args= | grep -F "sleep $SLEEP_N" | grep -vc grep)"
if [[ "$got" == '{"passed":1,"total":1}' && "$left" -eq 0 ]]; then
  pass "scorer: grandchild of a scoring test is killed with the run"
else
  fail "scorer grandchild gave '$got', $left sleep processes left"
fi

# --- every listed task: scoring tests fail on the untouched fixture, pass on the reference ---
TASKS="$ROOT/bench/tasks.txt"
LISTED=" "
while IFS= read -r id || [[ -n "$id" ]]; do
  case "$id" in ''|'#'*) continue ;; esac
  td="$ROOT/bench/tasks/$id"
  if [[ "$LISTED" == *" $id "* ]]; then fail "$id is listed twice in bench/tasks.txt"; continue; fi
  LISTED="$LISTED$id "
  if [[ ! -f "$td/task.txt" || ! -d "$td/fixture" || ! -d "$td/scoring" || ! -d "$td/reference" ]]; then
    fail "$id is missing task.txt, fixture/, scoring/ or reference/"; continue
  fi
  wt="$T/check-$id"
  if ! bash "$FIXTURE" "$td" "$wt" >/dev/null; then fail "$id fixture did not build"; continue; fi
  line="$(node "$SCORE" "$wt" "$td")"
  p0="$(echo "$line" | sed 's/.*"passed":\([0-9]*\).*/\1/')"; t0="$(echo "$line" | sed 's/.*"total":\([0-9]*\).*/\1/')"
  cp -R "$td/reference"/. "$wt"/
  line="$(node "$SCORE" "$wt" "$td")"
  p1="$(echo "$line" | sed 's/.*"passed":\([0-9]*\).*/\1/')"; t1="$(echo "$line" | sed 's/.*"total":\([0-9]*\).*/\1/')"
  if [[ "$t0" =~ ^[0-9]+$ && "$t0" -ge 1 && "$p0" -lt "$t0" && "$p1" == "$t1" && "$t1" == "$t0" ]]; then
    pass "$id untouched fails ($p0/$t0), reference passes ($p1/$t1)"
  else
    fail "$id untouched scores $p0/$t0, reference scores $p1/$t1"
  fi
done < "$TASKS"
for d in "$ROOT"/bench/tasks/*/; do
  id="$(basename "$d")"
  [[ "$LISTED" == *" $id "* ]] || fail "bench/tasks/$id exists but is not listed in bench/tasks.txt"
done

echo "$PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
