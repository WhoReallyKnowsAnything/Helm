#!/bin/bash
# test/test-out-log-spend.sh
# Runs the node tests for the out-log reader and the spend totals.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR/.." || exit 1

node --test test/out-log-events.test.js test/session-spend.test.js
