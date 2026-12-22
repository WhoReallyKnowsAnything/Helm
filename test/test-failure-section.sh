#!/bin/bash
# test/test-failure-section.sh
# Runs the node tests for the failure section builder (Phase 7, D-17).

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR/.." || exit 1

node --test test/failure-section.test.js
