#!/bin/bash
# test/test-startup-recap-prompt.sh
# Pins the ### Startup Recap wording in the drafting prompt: seed-run only, the
# Terminus-missing fallback, the not-already-in-Notion match, the call caps, the
# turn-id output and the order against ### Zero-Tasks Fallback. The seed text in
# launch-claude.sh stays unchanged (test-launch-resume.sh pins it).
# DRAFT=<copy> runs it against a scratch copy.
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DRAFT="${DRAFT:-$SCRIPT_DIR/../orchestration/prompts/task-drafting-mode.md}"
PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
has() { if printf '%s' "$1" | grep -qF -- "$2"; then pass "$3"; else fail "$3"; fi; }

RECAP=$(awk '/^### Startup Recap/{p=1} /^### Free-Form Pick-Up Matching/{p=0} p' "$DRAFT")
ZERO=$(awk '/^### Zero-Tasks Fallback/{p=1} /^### Startup Recap/{p=0} p' "$DRAFT")
[ -n "$RECAP" ] && [ -n "$ZERO" ] \
    || { echo "FAIL: a required section is missing in $DRAFT"; echo "Results: 0 passed, 1 failed"; exit 1; }

has "$RECAP" 'only on the seed run' "runs on the seed run only"
has "$RECAP" 'Never run it on a list request' "never on later turns"
has "$RECAP" 'Terminus is not available, so there is no session recap.' "Terminus-missing line"
has "$RECAP" 'select:mcp__terminus__recall_search' "resolves the Terminus tools through ToolSearch"
has "$RECAP" 'terminus sessions --json' "lists sessions from the main repo"
has "$RECAP" 'resumed session' "handles a resumed (pinned) session"
has "$RECAP" 'more than 1 `recall_search` and 1 `recall_get`' "call cap stated"
has "$RECAP" 'limit=8' "search limit cap"
has "$RECAP" 'at most 3 turn ids' "recall_get id cap"
has "$RECAP" 'first 600 characters' "recall_get text cap"
has "$RECAP" 'matches it by name or subject' "skips items already in Notion"
has "$RECAP" '`MEMORY.md`' "checks MEMORY.md"
has "$RECAP" 'turn <turn_id>' "each item names a turn id"
has "$RECAP" 'API-post-page' "adds an item on reply"
has "$RECAP" 'never blocks the Notion list' "recall failure never blocks the list"
has "$ZERO" 'run ### Startup Recap after this line too' "recap still runs after the Zero-Tasks line"

echo ""
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
