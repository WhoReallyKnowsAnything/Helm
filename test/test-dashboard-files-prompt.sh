#!/bin/bash
# test/test-dashboard-files-prompt.sh
# Pins the link between the drafting prompt and the dashboard-*.md files its sections moved to.
# DRAFT=<copy> runs it against a scratch copy, with the files read from the copy's folder.
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DRAFT="${DRAFT:-$SCRIPT_DIR/../orchestration/prompts/task-drafting-mode.md}"
DIR="$(dirname "$DRAFT")"
PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
has() { if printf '%s' "$1" | grep -qF -- "$2"; then pass "$3"; else fail "$3"; fi; }
# section <heading line>: that heading of DRAFT and its lines, up to the next heading.
section() { awk -v h="$1" '$0 == h {p=1; print; next} p && /^##/ {exit} p' "$DRAFT"; }

[ -f "$DRAFT" ] || { echo "FAIL: $DRAFT is missing"; echo "Results: 0 passed, 1 failed"; exit 1; }

for f in dashboard-example-draft.md dashboard-off-roadmap-wrap.md dashboard-board-stage.md dashboard-blocked-workers.md; do
    if [ -s "$DIR/$f" ]; then pass "$f exists and is not empty"; else fail "$f exists and is not empty"; continue; fi
    head="$(head -n 1 "$DIR/$f")"
    case "$head" in
        '#'*) has "$(section "$head")" "$f" "the prompt section '$head' names $f" ;;
        *) fail "$f starts with a heading" ;;
    esac
done

for p in "$DIR"/dashboard-*.md; do
    [ -e "$p" ] || continue
    has "$(cat "$DRAFT")" "${p##*/}" "the prompt names ${p##*/}"
done
for f in $(grep -oE 'dashboard-[A-Za-z0-9_-]+\.md' "$DRAFT" | sort -u); do
    if [ -f "$DIR/$f" ]; then pass "named file $f exists"; else fail "named file $f exists"; fi
done

RULES="$(section '## Rules Kept in Files')"
for s in 'cat .claude/orchestrator-root' '<orch_root>/orchestration/prompts/' 'stop that action' 'read it again'; do
    has "$RULES" "$s" "Rules Kept in Files holds: $s"
done
has "$(section '### Blocked Workers')" "Never answer a worker's prompt or approval yourself" "Blocked Workers pointer keeps the never-answer rule"

echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
