#!/bin/bash
# test/test-inventory-coverage.sh
# Offline check that the phase 1 name fixture the Swift sweep uses equals INVENTORY.md, and that every
# row is covered: a CONTEXT.md D-NN line for it, and (rows 6-79) a PLAN task citing that D-NN.
# Reads repo files only. Env overrides for mutation checks: INVENTORY, CONTEXT, PLANS_DIR, NAMES.
set -u
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PHASE="$REPO_DIR/.planning/_archive-slash-commands/1" # moved there when bbba7461 pruned the closed phase
INVENTORY="${INVENTORY:-$PHASE/INVENTORY.md}"
CONTEXT="${CONTEXT:-$PHASE/CONTEXT.md}"
PLANS_DIR="${PLANS_DIR:-$PHASE}"
NAMES="${NAMES:-$REPO_DIR/Tests/HelmTests/Fixtures/inventory-names.json}"
command -v jq >/dev/null && command -v perl >/dev/null || { echo "FAIL: jq and perl required"; exit 1; }
FAILS=0
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }

# Inventory rows: "N<TAB>name alias alias" from each `| N | command (aliases) |` line.
ROWS="$(perl -ne 'if (/^\| (\d+) \| ([^|]*?) \|/) { my ($n, $c) = ($1, $2); $c =~ s/[(),]/ /g; $c =~ s/\s+/ /g; $c =~ s/^ | $//g; print "$n\t$c\n" }' "$INVENTORY")"

# Check 1: exactly rows 1-79 in the inventory and in the fixture.
GOT="$(printf '%s\n' "$ROWS" | cut -f1 | tr '\n' ' ')"
WANT="$(seq 1 79 | tr '\n' ' ')"
if [ "$GOT" != "$WANT" ]; then
    for n in $(seq 1 79); do printf '%s\n' "$ROWS" | cut -f1 | grep -qx "$n" || fail "row $n: missing from INVENTORY.md (row count)"; done
    [ "$(printf '%s\n' "$ROWS" | cut -f1 | sort -u | wc -l | tr -d ' ')" = "$(printf '%s\n' "$ROWS" | wc -l | tr -d ' ')" ] || fail "INVENTORY.md has a repeated row number (row count)"
    [ "$(printf '%s\n' "$ROWS" | wc -l | tr -d ' ')" -le 79 ] || fail "INVENTORY.md has more than 79 rows (row count)"
fi
[ "$(jq -r '.rows | keys | map(tonumber) | sort | map(tostring) | join(" ")' "$NAMES")" = "$(seq 1 79 | tr '\n' ' ' | sed 's/ $//')" ] || fail "fixture rows are not exactly 1-79 (row count)"

# Check 2: fixture names equal the inventory's, and the headless list is the five names.
while IFS="$(printf '\t')" read -r n cell; do
    [ -n "$n" ] || continue
    want="$(printf '%s' "$cell" | tr ' ' '\n' | jq -R . | jq -sc .)"
    have="$(jq -c --arg n "$n" '.rows[$n].names // []' "$NAMES")"
    [ "$want" = "$have" ] || fail "row $n: fixture names $have differ from INVENTORY.md $want (names mismatch)"
done <<EOF
$ROWS
EOF
[ "$(jq -c '.headless' "$NAMES")" = '["heapdump","usage-credits","extra-usage","design-consent","design-revoke"]' ] || fail "fixture headless list is not the five names"

# Check 3: row N has a CONTEXT.md D-NN line; rows 6-79 also a PLAN task Decisions line citing D-(N+5).
for n in $(seq 1 79); do
    grep -qE "^- D-[0-9]+ \(row $n " "$CONTEXT" || fail "row $n: no CONTEXT.md D-NN line (uncovered)"
    [ "$n" -le 5 ] && continue
    d="$(printf 'D-%02d' $((n + 5)))"
    cat "$PLANS_DIR"/PLAN-*.md 2>/dev/null | grep -E '^- \*\*Decisions:\*\*' | grep -qE "${d}([^0-9]|\$)" || fail "row $n: no PLAN task cites $d (uncovered)"
done

[ $FAILS -eq 0 ] && { echo "PASS: inventory names and coverage match (79 rows)"; exit 0; }
exit 1
