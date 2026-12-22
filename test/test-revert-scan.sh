#!/bin/bash
# test/test-revert-scan.sh
# Exercises orchestration/lib/revert-scan.sh (Phase 7, D-11): one `reverted
# branch` line per revert commit on the base branch that names a stored tip or
# merge head, none twice, none for unrelated or malformed input. Real script,
# real git history in disposable fixture repositories. Plain bash, no framework.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCAN="$SCRIPT_DIR/../orchestration/lib/revert-scan.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

TMP_ROOT=$(mktemp -d)
trap 'rm -rf "$TMP_ROOT"' EXIT

LABEL="fx-branch"

g() { git -C "$R" -c user.name=test -c user.email=test@example.com "$@"; }

# new_fixture: a repo on main with .claude/ and a session branch merged --no-ff,
# plus its merged-tips.tsv. Sets R, TIP, HEAD_SHA, LOG, TIPS.
new_fixture() {
    R=$(mktemp -d "$TMP_ROOT/r.XXXXXX")
    git -C "$R" init -q -b main
    echo base > "$R/a.txt"
    g add a.txt && g commit -qm "seed"
    g checkout -q -b "session/$LABEL"
    echo changed > "$R/a.txt"
    g commit -qam "feat: the branch change"
    TIP=$(g rev-parse HEAD)
    g checkout -q main
    g merge -q --no-ff -m "Merge session/$LABEL" "session/$LABEL"
    HEAD_SHA=$(g rev-parse HEAD)
    mkdir -p "$R/.claude"
    LOG="$R/.claude/failure-log.jsonl"
    TIPS="$R/.claude/merged-tips.tsv"
    printf '%s\t%s\t%s\t2026-12-15T00:00:00Z\n' "$LABEL" "$TIP" "$HEAD_SHA" > "$TIPS"
}

lines() { if [ -f "$LOG" ]; then wc -l < "$LOG" | tr -d ' '; else echo 0; fi; }
field() { tail -n 1 "$LOG" | node -e 'let d="";process.stdin.on("data",c=>d+=c).on("end",()=>{const v=JSON.parse(d)[process.argv[1]];process.stdout.write(v==null?"null":String(v))})' "$1"; }

# scan: runs the script on R; sets SCAN_OUT, SCAN_EXIT.
scan() { SCAN_OUT=$("$SCAN" "$R" 2>&1); SCAN_EXIT=$?; }

# expect_none label: the last scan added no line (compared with $BEFORE), printed nothing, exit 0.
expect_none() {
    if [ "$(lines)" = "$BEFORE" ] && [ "$SCAN_EXIT" -eq 0 ] && [ -z "$SCAN_OUT" ]; then
        pass "$1"
    else
        fail "$1 (lines $BEFORE -> $(lines), exit=$SCAN_EXIT out=[$SCAN_OUT])"
    fi
}

# no revert: nothing
new_fixture
BEFORE=0
scan
expect_none "no revert adds nothing"

# a revert of the branch's commit: one line
g revert --no-edit "$TIP" >/dev/null 2>&1
REV=$(g rev-parse HEAD)
scan
if [ "$(lines)" = 1 ] && [ "$SCAN_EXIT" -eq 0 ] && [ -z "$SCAN_OUT" ] &&
    [ "$(field kind)" = "reverted branch" ] && [ "$(field source)" = revert-scan ] &&
    [ "$(field worker)" = "$LABEL" ] && [ "$(field path)" = a.txt ] &&
    [[ "$(field detail)" == "reverted on main: ${REV:0:12} "* ]] &&
    [[ "$(field tried)" == "reverted changes: "* ]]; then
    pass "a revert of the stored tip adds exactly one reverted branch line"
else
    fail "revert of the tip (lines=$(lines) exit=$SCAN_EXIT out=[$SCAN_OUT]): $(tail -n 1 "$LOG" 2>/dev/null)"
fi

# a second scan adds none
BEFORE=1
scan
expect_none "a second scan adds nothing"

# a revert of the merge commit (the stored merge head): one line
new_fixture
g revert -m 1 --no-edit "$HEAD_SHA" >/dev/null 2>&1
REV=$(g rev-parse HEAD)
scan
if [ "$(lines)" = 1 ] && [[ "$(field detail)" == "reverted on main: ${REV:0:12} "* ]] &&
    [ "$(field worker)" = "$LABEL" ] && [ "$SCAN_EXIT" -eq 0 ]; then
    pass "a revert of the stored merge head adds exactly one line"
else
    fail "revert of the merge head (lines=$(lines) exit=$SCAN_EXIT): $(tail -n 1 "$LOG" 2>/dev/null)"
fi

# a malformed tips line is skipped, the scan still exits 0
new_fixture
g revert --no-edit "$TIP" >/dev/null 2>&1
printf 'bad\tnot-a-sha\tnope\n' > "$TIPS"
BEFORE=0
scan
expect_none "a malformed tips line adds nothing"

# a missing tips file
rm -f "$TIPS"
scan
expect_none "a missing tips file adds nothing"

# a detached HEAD
new_fixture
g revert --no-edit "$TIP" >/dev/null 2>&1
g checkout -q --detach
scan
expect_none "a detached HEAD adds nothing"

# a revert of an unrelated commit
new_fixture
echo other > "$R/b.txt"
g add b.txt && g commit -qm "unrelated"
g revert --no-edit HEAD >/dev/null 2>&1
scan
expect_none "a revert of an unrelated commit adds nothing"

# a log path that is a directory: exit 0, nothing printed
new_fixture
g revert --no-edit "$TIP" >/dev/null 2>&1
mkdir "$LOG"
scan
if [ "$SCAN_EXIT" -eq 0 ] && [ -z "$SCAN_OUT" ]; then
    pass "an unwritable log leaves the exit status and output unchanged"
else
    fail "unwritable log (exit=$SCAN_EXIT out=[$SCAN_OUT])"
fi

echo ""
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"

[[ $FAIL_COUNT -eq 0 ]]
