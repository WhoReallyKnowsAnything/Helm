#!/bin/bash
# test/test-failure-groups.sh
# Runs the node tests for the failure grouping helper (prepare, apply, cost).

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR/.." || exit 1

node --test test/failure-groups.test.js
