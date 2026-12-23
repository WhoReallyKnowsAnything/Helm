#!/bin/bash
# orchestration/lib/test-failure.sh
# Sourced library: classifies a worker's shell call as a failed test run
# (Phase 7, D-12). Pure: reads no file, writes none. No `set -e`, no output on
# source.
#
# The three-part rule: the command's first simple command starts a known test
# runner, the output's last [exit:N] marker is non-zero, and some output line
# holds a failure signature. A non-zero exit alone is not enough: 13 of 19
# non-zero test-like commands measured on 2026-12-14 were not test failures.

declare -f session_state_flatten_message >/dev/null 2>&1 \
    || source "$(dirname "${BASH_SOURCE[0]}")/session-state.sh" 2>/dev/null || true

_TEST_FAILURE_RUNNERS=("swift test" "npm test" "npm run test" "pnpm test" "yarn test"
    "node --test" "pytest" "python -m pytest" "python3 -m pytest" "cargo test"
    "go test" "jest" "vitest" "make test" "bats")

# One ERE per signature, joined with |.
_TEST_FAILURE_SIGNATURE='^(FAIL|FAILED)[: ]|(^|[^0-9])[1-9][0-9]* (failed|failing|failures?)|(Failed|Failures|failures): *[1-9]|^# fail [1-9]|--- FAIL:|✘|Test Suite '"'"'.*'"'"' failed|Test Case '"'"'.*'"'"' failed|FAIL \([1-9][0-9]*\)'

# test_failure_runner command: 0 when the command's first simple command (up to
# the first && || ; | or newline, leading whitespace dropped) is a known runner
# alone or followed by a space, or starts `bash test/`. Pattern matching only:
# the hook calls it on every shell call, so no subshell and no process.
test_failure_runner() {
    local c="${1-}" r
    test_failure_first_command "$c"
    c="$TEST_FAILURE_FIRST"
    for r in "${_TEST_FAILURE_RUNNERS[@]}"; do
        [[ "$c" == "$r" || "$c" == "$r"[[:space:]]* ]] && return 0
    done
    [[ "$c" == "bash test/"* ]]
}

# test_failure_first_command command: sets TEST_FAILURE_FIRST to the command up
# to the first && || ; | or newline, leading whitespace dropped. A variable, not
# output, so callers pay no subshell.
# A rewriting hook may hand over `rtk <command>` or `<program> -c '<command>'`:
# both are looked through.
test_failure_first_command() {
    local c="${1-}" wrapped="^[^[:space:]]+ -c '(.*)'\$"
    [[ "$c" =~ $wrapped ]] && c="${BASH_REMATCH[1]}"
    c="${c%%$'\n'*}"; c="${c%%;*}"; c="${c%%|*}"; c="${c%%&&*}"
    c="${c#"${c%%[![:space:]]*}"}"
    TEST_FAILURE_FIRST="${c#rtk }"
}

# test_failure_match command text: 0 and prints `exit <N>: <first signature
# line>` (flattened, cut to 200) when the command is a runner, the last
# [exit:N] marker in text is non-zero and a line holds a failure signature.
# Prints nothing and returns 1 otherwise, including when there is no marker.
test_failure_match() {
    test_failure_runner "${1-}" || return 1
    local text="${2-}" code line
    code=$(printf '%s\n' "$text" | LC_ALL=C grep -ao '\[exit:[0-9]*\]' | tail -n 1 | tr -dc '0-9')
    [[ -n "$code" && "$code" != *[!0-9]* && "$((10#$code))" -ne 0 ]] || return 1
    line=$(printf '%s\n' "$text" | LC_ALL=C grep -aE -m 1 -e "$_TEST_FAILURE_SIGNATURE") || return 1
    session_state_flatten_message "exit $((10#$code)): $line"
}

return 0 2>/dev/null || true
