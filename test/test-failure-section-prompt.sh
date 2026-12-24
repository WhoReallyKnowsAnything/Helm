#!/bin/bash
# test/test-failure-section-prompt.sh
# Pins the failure-section rule in Step 7 of the drafting prompt (Phase 7, D-17, D-06): one rule,
# before ### Board Stage Dispatch, at most 700 bytes, with its two outcomes named.
# DRAFT=<copy> runs it against a scratch copy.
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DRAFT="${DRAFT:-$SCRIPT_DIR/../orchestration/prompts/task-drafting-mode.md}"
PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
ok() { if [ "$2" = yes ]; then pass "$1"; else fail "$1"; fi; }

[ -f "$DRAFT" ] || { echo "FAIL: $DRAFT is missing"; echo "Results: 0 passed, 1 failed"; exit 1; }

COUNT=$(grep -c -- '--failure-section' "$DRAFT")
ok "the prompt holds --failure-section exactly once (found $COUNT)" "$([ "$COUNT" = 1 ] && echo yes || echo no)"

RULE_LINE=$(grep -n -- '--failure-section' "$DRAFT" | head -n 1 | cut -d: -f1)
BOARD_LINE=$(grep -n '^### Board Stage Dispatch' "$DRAFT" | head -n 1 | cut -d: -f1)
ok "the rule comes before ### Board Stage Dispatch" "$([ -n "$RULE_LINE" ] && [ -n "$BOARD_LINE" ] && [ "$RULE_LINE" -lt "$BOARD_LINE" ] && echo yes || echo no)"
ok "no line after the Board Stage heading holds it" "$([ -n "$BOARD_LINE" ] && ! tail -n +"$BOARD_LINE" "$DRAFT" | grep -qF -- '--failure-section' && echo yes || echo no)"

RULE="$(sed -n "${RULE_LINE:-0}p" "$DRAFT")"
BYTES=$(printf '%s' "$RULE" | wc -c | tr -d ' ')
ok "the rule's paragraph is at most 700 bytes (is $BYTES)" "$([ "$BYTES" -gt 0 ] && [ "$BYTES" -le 700 ] && echo yes || echo no)"
ok "the rule says what to do when it prints nothing, and that the text goes unchanged" \
    "$(printf '%s' "$RULE" | grep -qF 'prints nothing' && printf '%s' "$RULE" | grep -qF 'unchanged' && echo yes || echo no)"

STEP7=$(awk '/^7\. \*\*Send/{p=1} /^8\. \*\*Delivery/{p=0} p' "$DRAFT")
ok "the rule sits in Step 7 (Dispatch and Delivery)" "$(printf '%s' "$STEP7" | grep -qF -- '--failure-section' && echo yes || echo no)"

BOARD=$(awk '/^### Board Stage Dispatch/{p=1} /^### Worker Check-In/{p=0} p' "$DRAFT")
MOVED=$(cat "$(dirname "$DRAFT")/dashboard-board-stage.md" 2>/dev/null)
ok "the Board Stage section and its file hold neither --failure-section nor failure" \
    "$([ -n "$BOARD" ] && [ -n "$MOVED" ] && ! printf '%s\n%s' "$BOARD" "$MOVED" | grep -qiF -e '--failure-section' -e 'failure' && echo yes || echo no)"

echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
