#!/bin/bash
# test/test-test-failure.sh
# Exercises orchestration/lib/test-failure.sh (Phase 7, D-12): the verdict per
# runner family, the three outputs measured on 2026-12-14, and the compound and
# boundary command cases. The library is pure, so fixtures are held strings.
# Plain bash, no framework.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=../orchestration/lib/test-failure.sh
source "$REPO_ROOT/orchestration/lib/test-failure.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

# expect_match label command text want-line
expect_match() {
    local out
    out=$(test_failure_match "$2" "$3"); local rc=$?
    if [ "$rc" -eq 0 ] && [ "$out" = "$4" ]; then pass "$1"; else fail "$1 (rc=$rc out=[$out])"; fi
}

# expect_none label command text
expect_none() {
    local out
    out=$(test_failure_match "$2" "$3"); local rc=$?
    if [ "$rc" -eq 1 ] && [ -z "$out" ]; then pass "$1"; else fail "$1 (rc=$rc out=[$out])"; fi
}

# --- the three outputs measured on 2026-12-14 ---
expect_match "measured: Results 4 failed, exit 1 matches" "bash test/t.sh" \
    $'Results: 67 passed, 4 failed\n[exit:1]' "exit 1: Results: 67 passed, 4 failed"
expect_none "measured: Passed 23 Failed 0 rc=1, exit 1 does not match" "bash test/t.sh" \
    $'Passed: 23 Failed: 0\nrc=1\n[exit:1]'
expect_none "measured: cmp No such file, exit 2 does not match" "bash test/t.sh" \
    $'cmp: a: No such file or directory\n[exit:2]'

# --- one failing output per runner family ---
expect_match "swift test: Test Suite failed" "swift test" \
    $'Test Suite \'All tests\' failed at 2026\n[exit:1]' "exit 1: Test Suite 'All tests' failed at 2026"
expect_match "swift test: check-mark failure" "swift test" \
    $'ok\n✘ Test x failed\n[exit:1]' "exit 1: ✘ Test x failed"
expect_match "node --test: # fail 2" "node --test" $'# pass 3\n# fail 2\n[exit:1]' "exit 1: # fail 2"
expect_match "pytest: FAILED line" "pytest -q" $'FAILED tests/x.py::t\n= 2 failed, 3 passed\n[exit:1]' \
    "exit 1: FAILED tests/x.py::t"
expect_match "pytest: summary only" "python3 -m pytest" $'= 2 failed, 3 passed in 1s\n[exit:1]' \
    "exit 1: = 2 failed, 3 passed in 1s"
expect_match "jest: Tests 1 failed" "jest" $'Tests:       1 failed, 5 passed\n[exit:1]' \
    "exit 1: Tests:       1 failed, 5 passed"
expect_match "go test: --- FAIL" "go test ./..." $'--- FAIL: TestX (0.00s)\n[exit:1]' \
    "exit 1: --- FAIL: TestX (0.00s)"
expect_match "cargo test: test result FAILED" "cargo test" \
    $'test result: FAILED. 1 passed; 1 failed; 0 ignored\n[exit:101]' \
    "exit 101: test result: FAILED. 1 passed; 1 failed; 0 ignored"
expect_match "bash test/: FAIL: name" "bash test/test-x.sh" $'PASS: a\nFAIL: name\n[exit:1]' \
    "exit 1: FAIL: name"

# --- the exit and marker rule, checked once ---
expect_none "exit 0 with a signature does not match" "pytest" $'= 2 failed, 3 passed\n[exit:0]'
expect_none "no exit marker does not match" "node --test" $'# fail 2'

# --- first simple command decides ---
expect_none "cd x && bash test/t.sh is compound, not a runner" "cd x && bash test/t.sh" \
    $'FAIL: name\n[exit:1]'
expect_match "bash test/t.sh && echo done starts a runner" "bash test/t.sh && echo done" \
    $'FAIL: name\n[exit:1]' "exit 1: FAIL: name"
expect_none "echo \"swift test\" is not a runner" 'echo "swift test"' $'FAIL: name\n[exit:1]'

# --- boundary names ---
expect_none "swift testing is not a runner" "swift testing" $'FAIL: name\n[exit:1]'
expect_none "pytestx is not a runner" "pytestx" $'FAIL: name\n[exit:1]'

# --- a zero count is not a failure ---
expect_none "0 failed with no other signature does not match" "swift test" $'10 passed, 0 failed\n[exit:1]'

# --- rtk summary (`rtk pipe --filter vitest`, rtk 1.3.0) ---
expect_match "rtk vitest: FAIL (1) matches" "rtk vitest run" \
    $'PASS (0) FAIL (1)\n\nTime: 200ms\n[exit:1]' "exit 1: PASS (0) FAIL (1)"
expect_match "rtk jest: FAIL (12) matches" "rtk jest" \
    $'PASS (3) FAIL (12)\n[exit:1]' "exit 1: PASS (3) FAIL (12)"
expect_none "rtk FAIL (0) does not match" "rtk vitest run" $'PASS (4) FAIL (0)\n\nTime: 200ms\n[exit:1]'

# --- long failure line: one line, cut to 200 ---
LONG=$(printf 'x%.0s' $(seq 1 300))
OUT=$(test_failure_match "bash test/t.sh" "FAIL: $LONG"$'\n[exit:1]')
if [ "${#OUT}" -le 200 ] && [[ "$OUT" == "exit 1: FAIL: xxx"* ]] && [[ "$OUT" != *$'\n'* ]]; then
    pass "long failure line is cut to 200 characters on one line"
else
    fail "long failure line (len=${#OUT})"
fi

echo ""
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"

[[ $FAIL_COUNT -eq 0 ]]
