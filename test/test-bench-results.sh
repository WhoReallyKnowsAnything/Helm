#!/bin/bash
# test/test-bench-results.sh
# bench/lib/results.js accepts the canned good pair, names each plausible corruption,
# reports a non-JSON file without crashing, and passes every committed results file.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
CHECK="$REPO_DIR/bench/lib/results.js"
BASE="$SCRIPT_DIR/fixtures/bench-results-base.json"
CHANGE="$SCRIPT_DIR/fixtures/bench-results-change.json"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

SCRATCH="$(mktemp -d /tmp/bresults.XXXXXX)"
trap 'rm -rf "$SCRATCH"' EXIT

OUT="$(node "$CHECK" check "$BASE" "$CHANGE" 2>&1)"; RC=$?
[ "$RC" = 0 ] && [ "$(echo "$OUT" | grep -c '^ok ')" = 2 ] && pass "the canned pair passes" || fail "canned pair: rc=$RC out=$OUT"

# mutate <name> <jq filter> <expected problem text>
mutate() {
  jq "$2" "$BASE" > "$SCRATCH/$1.json"
  OUT="$(node "$CHECK" check "$SCRATCH/$1.json" 2>&1)"; RC=$?
  [ "$RC" = 1 ] && echo "$OUT" | grep -q -- "$3" && pass "$1 is caught" || fail "$1: rc=$RC out=$OUT"
}
mutate no-aggregate 'del(.aggregate)' 'aggregate is missing'
mutate passed-above-total '.tasks[0].passed = 7 | .aggregate.passed = 15' 'passed is above total'
mutate path-in-value '.claudeVersion = "/Users/x/y"' 'absolute path'
mutate aggregate-off-by-one '.aggregate.passed = 13' 'aggregate.passed is not the sum'
mutate short-sha '.baseSha = (.baseSha | .[1:])' 'baseSha must be 40'
mutate bad-endedby '.tasks[0].endedBy = "crashed"' 'endedBy must be'
mutate duplicate-cell '.reps = 2 | .tasks += .tasks | .aggregate |= map_values(. * 2)' 'duplicate cell'
mutate rep-above-reps '.tasks[0].rep = 2' 'rep is above reps'
mutate missing-rep '.reps = 2' 'cells for 2 reps'

echo "not json {" > "$SCRATCH/garbage.json"
OUT="$(node "$CHECK" check "$SCRATCH/garbage.json" 2>&1)"; RC=$?
[ "$RC" = 1 ] && echo "$OUT" | grep -q 'not JSON' && pass "non-JSON file is reported, not a crash" || fail "garbage: rc=$RC out=$OUT"

# Every committed results file passes (none exist before Plan 5).
shopt -s nullglob
FILES=("$REPO_DIR"/bench/results/*/*.json)
if [ "${#FILES[@]}" -eq 0 ]; then
  pass "no committed results files to check"
else
  OUT="$(node "$CHECK" check "${FILES[@]}" 2>&1)" && pass "every committed results file passes" || fail "committed results: $OUT"
fi

echo ""
echo "Passed: $PASS_COUNT  Failed: $FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
