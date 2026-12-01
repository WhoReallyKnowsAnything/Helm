#!/bin/bash
# test/phase-1-gates.sh
# Phase 1 closing gates (AC7), run from the repo root in order: swift build, swift test, design gates, grid lint.
# Not named test-*.sh on purpose: test/run-all.sh would run `swift test` inside its 120 s limit.
# Prints one PASS or FAIL line per gate and stops at the first failure (exit 1).
set -u
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || exit 2

gate() {
    local name="$1"; shift
    if "$@"; then echo "PASS $name"; else echo "FAIL $name"; exit 1; fi
}

gate "swift build" swift build
gate "swift test" swift test
gate "design-gates" zsh scripts/design-gates.sh
gate "grid-lint" zsh scripts/grid-lint.sh
echo "PASS phase 1 gates"
