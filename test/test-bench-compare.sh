#!/bin/bash
# test/test-bench-compare.sh
# bench/compare.js prints per-task and whole-run score and cost deltas (change minus base)
# for the canned pair, in both directions, with no verdict wording and no threshold.
# Expected figures are worked out by hand from test/fixtures/bench-results-*.json.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
COMPARE="$REPO_DIR/bench/compare.js"
BASE="$SCRIPT_DIR/fixtures/bench-results-base.json"
CHANGE="$SCRIPT_DIR/fixtures/bench-results-change.json"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

SCRATCH="$(mktemp -d /tmp/bcompare.XXXXXX)"
trap 'rm -rf "$SCRATCH"' EXIT

OUT="$(node "$COMPARE" "$BASE" "$CHANGE" 2>&1)"; RC=$?
[ "$RC" = 0 ] && pass "canned pair exits 0" || fail "canned pair: rc=$RC"

# line_has <output> <task> <fragment>...: the task's row holds every fragment
line_has() {
  local out="$1" task="$2" line; shift 2
  line="$(echo "$out" | grep -E "^$task +" | head -1)"
  for f in "$@"; do echo "$line" | grep -qF -- "$f" || return 1; done
}

line_has "$OUT" off-by-one '4/6 66.7%' '6/6 100.0%' '+33.3 pp' '$0.3000' '$0.2400' '-$0.0600' \
  && pass "off-by-one figures" || fail "off-by-one row: $OUT"
line_has "$OUT" docstring '8/8 100.0%' '6/8 75.0%' '-25.0 pp' '$0.2000' '$0.2600' '+$0.0600' \
  && pass "docstring figures" || fail "docstring row: $OUT"
line_has "$OUT" all '12/14 85.7%' '+0.0 pp' '$0.5000' '+$0.0000' \
  && [ "$(echo "$OUT" | grep -E '^all ' | grep -o '12/14 85.7%' | wc -l)" -eq 2 ] \
  && pass "all row: same score and cost on both sides, zero deltas" || fail "all row: $OUT"
echo "$OUT" | head -1 | grep -qx 'bench compare: sonnet, base aaaaaaaaaaaa vs change bbbbbbbbbbbb, reps 1' \
  && pass "first line names model, short SHAs and reps" || fail "first line: $(echo "$OUT" | head -1)"
echo "$OUT" | grep -q '^note:' && pass "note line about run-to-run noise" || fail "no note line"

echo "$OUT" | grep -qiE 'PASS|FAIL|regress|improv|better|worse' \
  && fail "verdict wording in output: $OUT" || pass "output has no verdict wording"

# refused <name> <base file> <change file> <text stderr must hold>: exit 2, no table
refused() {
  local out rc
  out="$(node "$COMPARE" "$2" "$3" 2>"$SCRATCH/err")"; rc=$?
  [ "$rc" = 2 ] && [ -z "$out" ] && grep -qF -- "$4" "$SCRATCH/err" \
    && pass "$1 refused" || fail "$1: rc=$rc out=$out err=$(cat "$SCRATCH/err")"
}
refused swapped-pair "$CHANGE" "$BASE" 'not a base result'
refused two-base-files "$BASE" "$BASE" 'not a change result'
for f in baseSha changeSha; do
  jq ".$f = \"$(printf 'c%.0s' {1..40})\"" "$CHANGE" > "$SCRATCH/$f.json"
  refused "other-$f" "$BASE" "$SCRATCH/$f.json" "different $f"
done
jq '.modelAlias = "opus"' "$CHANGE" > "$SCRATCH/model.json"
refused other-model "$BASE" "$SCRATCH/model.json" 'different modelAlias'
# models_pair <name> <alias> <base models> <change models>: the canned pair with these models, as <name>-{base,change}.json
models_pair() {
  jq --arg a "$2" --argjson m "$3" '.modelAlias = $a | .models = $m' "$BASE" > "$SCRATCH/$1-base.json"
  jq --arg a "$2" --argjson m "$4" '.modelAlias = $a | .models = $m' "$CHANGE" > "$SCRATCH/$1-change.json"
}
models_pair version sonnet '["claude-sonnet-5"]' '["claude-sonnet-5-6"]'
refused other-main-model-version "$SCRATCH/version-base.json" "$SCRATCH/version-change.json" 'different main model'
models_pair fallback ergo '["x-1","y-1"]' '["x-1","y-2"]'
refused no-alias-id-other-list "$SCRATCH/fallback-base.json" "$SCRATCH/fallback-change.json" 'different main model'
models_pair side sonnet '["claude-sonnet-5-6"]' '["claude-haiku-5-5","claude-sonnet-5-6"]'
models_pair order ergo '["x-1","y-1"]' '["y-1","x-1"]'
for n in side order; do
  node "$COMPARE" "$SCRATCH/$n-base.json" "$SCRATCH/$n-change.json" >/dev/null 2>"$SCRATCH/err" \
    && pass "$n: same main model accepted" || fail "$n: $(cat "$SCRATCH/err")"
done
jq 'del(.models)' "$CHANGE" > "$SCRATCH/no-models.json"
refused no-models-list "$BASE" "$SCRATCH/no-models.json" 'models must be an array'

jq 'del(.aggregate)' "$BASE" > "$SCRATCH/broken.json"
BROKEN="$(node "$COMPARE" "$SCRATCH/broken.json" "$CHANGE" 2>"$SCRATCH/err")"; RC=$?
[ "$RC" = 2 ] && [ -z "$BROKEN" ] && grep -q 'aggregate' "$SCRATCH/err" \
  && pass "broken input exits 2 with the problem on stderr and no table" || fail "broken: rc=$RC out=$BROKEN err=$(cat "$SCRATCH/err")"

# Pair flags: the clean pair is silent; each unlike-for-like cause gives exactly one warning naming it.
echo "$OUT" | grep -q '^warning:' && fail "clean pair printed a warning" || pass "clean pair prints no warning"

# flag <name> <side: base|change> <jq filter> <text the one warning must hold>
flag() {
  local args out rc w
  if [ "$2" = base ]; then
    jq "$3" "$BASE" > "$SCRATCH/$1.json"; args=("$SCRATCH/$1.json" "$CHANGE")
  else
    jq "$3" "$CHANGE" > "$SCRATCH/$1.json"; args=("$BASE" "$SCRATCH/$1.json")
  fi
  out="$(node "$COMPARE" "${args[@]}" 2>&1)"; rc=$?
  w="$(echo "$out" | grep '^warning:')"
  [ "$rc" = 0 ] && [ "$(echo "$w" | wc -l)" -eq 1 ] && echo "$w" | grep -qF -- "$4" \
    && pass "$1 flagged" || fail "$1: rc=$rc out=$out"
}
flag rules change '.rulesFingerprint = "mixed"' 'rules fingerprint differs'
flag claude-version change '.claudeVersion = "2.1.301"' 'claude version differs'
flag timed-out change '.tasks[1].endedBy = "timed-out"' 'timed-out cells: change docstring'
flag cost-uncomputable base '.tasks[0].costComputable = false' 'cost not computable, so its cost delta cannot be trusted: base off-by-one'
flag reps change '.reps = 2 | .tasks += [.tasks[] | .rep = 2] | .aggregate |= map_values(. * 2)' 'rep count differs'
# The clean pair (equal totals) and the reps flag (more reps, same totals per run) above also prove this warning stays silent.
flag test-count change '.tasks[0].total = 8 | .aggregate.total += 2' 'number of tests differs, so the score delta cannot be trusted: off-by-one (base 6, change 8)'
flag missing-task change '.tasks |= [.[0]] | .aggregate = {passed:6,total:6,costUsd:0.24,tokens:900,turns:2,wallSecs:90}' 'left out of the comparison: docstring (base only); compared: off-by-one'

echo ""
echo "Passed: $PASS_COUNT  Failed: $FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
