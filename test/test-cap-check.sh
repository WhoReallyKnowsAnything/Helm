#!/bin/bash
# test/test-cap-check.sh
# Runs the node tests for the cap check (orchestration/lib/cap-check.js).

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR/.." || exit 1

node --test test/cap-check.test.js
