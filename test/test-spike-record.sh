#!/bin/bash
# test/test-spike-record.sh
# Offline check of the phase 1 spike record: every spike row has a verdict, every invalidated
# row a non-empty fallback, every validated row non-empty evidence. Reads repo files only.
set -u
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
J="${SPIKE_JSON:-$REPO_DIR/Tests/HelmTests/Fixtures/spike-verdicts.json}"
command -v jq >/dev/null || { echo "FAIL: jq required"; exit 1; }
FAILS=0
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }

# one command name per spike row (plan 1 first truth) plus the D-03 CLI flags
NAMES="status install-slack-app install-github-app passes stickers powerup desktop export diff rate-limit-options hooks memory sandbox reload-plugins skills branch fork background cd rewind plan tasks subtask workflows bug feedback remote-control teleport web-setup remote-env autofix-pr artifacts design-login chrome ide --resume-session-at"
for n in $NAMES; do
    v="$(jq -r --arg n "$n" '.[$n].verdict // ""' "$J" 2>/dev/null)"
    case "$v" in
        validated) jq -e --arg n "$n" '(.[$n].evidence // "") | length > 0' "$J" >/dev/null || fail "$n: validated without evidence" ;;
        invalidated) jq -e --arg n "$n" '.[$n].fallback | ((.kind == "note" and ((.text // "") | length > 0)) or (.kind == "openURL" and ((.url // "") | length > 0)))' "$J" >/dev/null || fail "$n: invalidated without a note text or openURL url" ;;
        *) fail "$n: no verdict" ;;
    esac
done
[ $FAILS -eq 0 ] && { echo "PASS: spike record complete"; exit 0; }
exit 1
