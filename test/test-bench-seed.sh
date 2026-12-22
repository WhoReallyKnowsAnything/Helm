#!/bin/bash
# test/test-bench-seed.sh
# The committed Sonnet seed pair (Phase 4 D-14): one key folder, two tracked files,
# same two tasks on both sides, one shared pair identity, and compare prints it.
# Shape is checked by test-bench-results.sh; real figures vary run to run and are not pinned.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_DIR" || exit 1

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }

shopt -s nullglob
KEYS=(bench/results/*/)
check "bench/results holds exactly one key folder" '[ "${#KEYS[@]}" -eq 1 ]'
[ "${#KEYS[@]}" -eq 1 ] || { echo "Passed: $PASS_COUNT  Failed: $FAIL_COUNT"; exit 1; }
DIR="${KEYS[0]%/}"
KEY="$(basename "$DIR")"
BASE="$DIR/sonnet-base.json"
CHANGE="$DIR/sonnet-change.json"

check "the key folder holds exactly the two files" '[ "$(ls "$DIR" | wc -l | tr -d " ")" = 2 ] && [ -f "$BASE" ] && [ -f "$CHANGE" ]'
check "both files are tracked in git" 'git ls-files --error-unmatch "$BASE" "$CHANGE" >/dev/null 2>&1'

for F in "$BASE" "$CHANGE"; do
  check "$F: sonnet, one rep, two distinct tasks" \
    'jq -e ".modelAlias == \"sonnet\" and .reps == 1 and (.tasks | length) == 2 and ([.tasks[].task] | unique | length) == 2" "$F" >/dev/null'
  check "$F: tasks are listed in bench/tasks.txt" \
    'for T in $(jq -r ".tasks[].task" "$F"); do grep -qx "$T" bench/tasks.txt || exit 1; done'
  check "$F: each record has numeric passed, total, costUsd" \
    'jq -e "[.tasks[] | (.passed|type) == \"number\" and (.total|type) == \"number\" and (.costUsd|type) == \"number\"] | all" "$F" >/dev/null'
  check "$F: aggregate cost is above 0 (a real run was priced)" 'jq -e ".aggregate.costUsd > 0" "$F" >/dev/null'
  check "$F: baseSha and changeSha are 40 hex" \
    'jq -e "(.baseSha|test(\"^[0-9a-f]{40}$\")) and (.changeSha|test(\"^[0-9a-f]{40}$\"))" "$F" >/dev/null'
done

check "key folder starts with the first 12 characters of baseSha" '[[ "$KEY" == "$(jq -r ".baseSha[:12]" "$BASE")"* ]]'
check "variant is base in the first file and change in the second" \
  '[ "$(jq -r .variant "$BASE")" = base ] && [ "$(jq -r .variant "$CHANGE")" = change ]'
check "both files carry the same shas and prompt hashes" \
  '[ "$(jq -c "[.baseSha,.changeSha,.basePromptHash,.changePromptHash]" "$BASE")" = "$(jq -c "[.baseSha,.changeSha,.basePromptHash,.changePromptHash]" "$CHANGE")" ]'
check "both files name the same two tasks" \
  '[ "$(jq -c "[.tasks[].task] | sort" "$BASE")" = "$(jq -c "[.tasks[].task] | sort" "$CHANGE")" ]'

OUT="$(node bench/compare.js "$BASE" "$CHANGE" 2>&1)"; RC=$?
check "compare exits 0 on the pair" '[ "$RC" = 0 ]'
check "compare prints both tasks and the all row" \
  'for T in $(jq -r ".tasks[].task" "$BASE") all; do echo "$OUT" | grep -q "^$T " || exit 1; done'

echo ""
echo "Passed: $PASS_COUNT  Failed: $FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
