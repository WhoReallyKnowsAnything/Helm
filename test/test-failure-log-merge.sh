#!/usr/bin/env bash
# test/test-failure-log-merge.sh
# merge-review.sh and the project's failure log (Phase 7 Plan 1, D-09, D-11, AC1,
# AC2). The real script runs against real fixture repositories; only tmux and
# osascript are stubbed, as in test-merge-review.sh.
set -u
# Fixed commit dates: two fixtures built at the same path print the same shas.
export GIT_AUTHOR_DATE="2020-01-01T00:00:00Z" GIT_COMMITTER_DATE="2020-01-01T00:00:00Z"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MERGE_REVIEW="$SCRIPT_DIR/../orchestration/merge-review.sh"
FAIL=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAIL=1; }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
STUB_BIN="$TMP/bin"; mkdir -p "$STUB_BIN"
printf '#!/bin/bash\nexit 0\n' > "$STUB_BIN/osascript"
printf '#!/bin/bash\nexit 0\n' > "$STUB_BIN/tmux"
chmod +x "$STUB_BIN/osascript" "$STUB_BIN/tmux"

wait_for() { local i; for i in $(seq 1 30); do "$@" && return 0; sleep 1; done; return 1; }

# fixture root label -> a repository on main with session/<label> in a linked worktree
fixture() {
    rm -rf "$1"; mkdir -p "$1/.claude/worktrees"
    git -C "$1" init -q -b main
    git -C "$1" config user.email t@example.com; git -C "$1" config user.name T
    echo root > "$1/README.md"; git -C "$1" add README.md; git -C "$1" commit -q -m initial
    git -C "$1" worktree add -q -b "session/$2" "$1/.claude/worktrees/$2" main
    echo feature > "$1/.claude/worktrees/$2/feature.txt"
    git -C "$1/.claude/worktrees/$2" add feature.txt
    git -C "$1/.claude/worktrees/$2" commit -q -m feature
}
# edit_readme repo text message: commits a README.md edit in repo (a worktree or the main checkout)
edit_readme() { echo "$2" > "$1/README.md"; git -C "$1" commit -q -am "$3"; }

# merge root label [--yes]: output and status of one merge-review run (stdin answers n)
merge() {
    local args=(--merge); [ "${3:-}" = --yes ] && args+=(--yes)
    (cd "$1" && printf 'n\n' | PATH="$STUB_BIN:$PATH" "$MERGE_REVIEW" "$2" "${args[@]}" 2>&1)
}
log_of() { echo "$1/.claude/failure-log.jsonl"; }
count() { if [ -f "$1" ]; then wc -l < "$1" | tr -d ' '; else echo 0; fi; }
torn_down() { grep -q "Teardown finished" "$1/.claude/merge-review-$2.log" 2>/dev/null; }

R="$TMP/conflict"; L="conflict-one"
conflict_fixture() {
    fixture "$R" "$L"
    edit_readme "$R/.claude/worktrees/$L" branch "branch edits README"
    edit_readme "$R" main "main edits README"
}

# A content conflict: git merge-tree exits 1 and names the file.
conflict_fixture
OUT1="$(merge "$R" "$L" --yes)"; RC1=$?
LOG="$(log_of "$R")"
if [ "$(count "$LOG")" = 1 ] && jq -e '.kind=="failed merge-review" and .source=="merge-review" and .worker=="conflict-one" and .path=="README.md" and (.detail|startswith("git merge-tree failed (exit code 1): CONFLICT")) and (.time|test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$")) and (.tried|startswith("branch changes:"))' "$LOG" >/dev/null; then
  pass "a conflicting branch adds exactly one failed merge-review line with the file, label, time and branch changes"
else fail "conflict line: $(cat "$LOG" 2>/dev/null)"; fi

# The same scenario with the log path a directory: same status, same output (AC2).
conflict_fixture
mkdir "$R/.claude/failure-log.jsonl"
OUT2="$(merge "$R" "$L" --yes)"; RC2=$?
if [ "$RC1" = "$RC2" ] && [ "$RC1" = 1 ] && [ "$OUT1" = "$OUT2" ]; then
  pass "an unwritable failure log leaves the conflict run's exit status and output as they were"
else fail "unwritable log: rc $RC1/$RC2"; fi

# Unrelated histories: git merge-tree fails with no file to name.
R="$TMP/orphan"; L="orphan-one"
fixture "$R" "$L"
git -C "$R" worktree remove --force "$R/.claude/worktrees/$L"
git -C "$R" branch -D "session/$L" >/dev/null
git -C "$R" branch "session/$L" "$(git -C "$R" commit-tree "$(git -C "$R" mktree </dev/null)" -m orphan)"
merge "$R" "$L" --yes >/dev/null; LOG="$(log_of "$R")"
if [ "$(count "$LOG")" = 1 ] && jq -e '.path==null and .worker=="orphan-one" and (.detail|startswith("git merge-tree failed (exit code 128)"))' "$LOG" >/dev/null; then
  pass "a branch with no shared history adds one line from the failed git merge-tree, with no path"
else fail "orphan line: $(cat "$LOG" 2>/dev/null)"; fi

# A dirty main checkout: merge-tree passes, git merge refuses.
R="$TMP/dirty"; L="dirty-one"
fixture "$R" "$L"
edit_readme "$R/.claude/worktrees/$L" branch "branch edits README"
echo local >> "$R/README.md"
OUT="$(merge "$R" "$L" --yes)"; LOG="$(log_of "$R")"
if [ "$(count "$LOG")" = 1 ] && echo "$OUT" | grep -q "Merge failed" && jq -e '.path==null and (.detail|startswith("git merge failed: "))' "$LOG" >/dev/null; then
  pass "a failed git merge adds one line starting git merge failed, with no path"
else fail "merge failed line: $(cat "$LOG" 2>/dev/null) out: $OUT"; fi

# A wrap-up fold that conflicts (the detached teardown writes it).
R="$TMP/fold"; L="fold-one"
fixture "$R" "$L"
mkdir -p "$R/.planning" "$R/.claude/worktrees/$L/.planning"
echo "phase: 0" > "$R/.planning/STATE.md"; git -C "$R" add .planning/STATE.md; git -C "$R" commit -q -m state
git -C "$R/.claude/worktrees/$L" merge -q main >/dev/null 2>&1
echo "phase: main" > "$R/.planning/STATE.md"; git -C "$R" commit -q -am "main edits STATE"
echo "phase: worker" > "$R/.claude/worktrees/$L/.planning/STATE.md"
merge "$R" "$L" --yes >/dev/null; wait_for torn_down "$R" "$L"; LOG="$(log_of "$R")"
if [ "$(count "$LOG")" = 1 ] && jq -e '.path==".planning/STATE.md" and .worker=="fold-one" and (.detail|startswith("could not fold wrap-up commit into main: CONFLICT")) and (.tried|startswith("branch changes:"))' "$LOG" >/dev/null; then
  pass "a conflicting wrap-up fold adds one line naming the conflicted file"
else fail "fold line: $(cat "$LOG" 2>/dev/null)"; fi

# Declined at the prompt: nothing is recorded.
R="$TMP/declined"; L="declined-one"
fixture "$R" "$L"
OUT="$(merge "$R" "$L")"
if echo "$OUT" | grep -q "Merge cancelled" && [ "$(count "$(log_of "$R")")" = 0 ]; then
  pass "a merge declined with n adds no line"
else fail "declined: $OUT"; fi

# A clean merge: nothing is recorded.
R="$TMP/clean"; L="clean-one"
fixture "$R" "$L"
merge "$R" "$L" --yes >/dev/null; wait_for torn_down "$R" "$L"
[ "$(count "$(log_of "$R")")" = 0 ] && ! git -C "$R" show-ref --verify --quiet "refs/heads/session/$L" \
  && pass "a clean merge adds no line" || fail "clean merge: $(cat "$(log_of "$R")" 2>/dev/null)"

# --- merged-tips.tsv (D-11): the merged tip, the merge head and the time -------
# A diverged base gives a real merge commit, so the tip and the head differ.
ISO='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
merged_fixture() { # root label: base moved on, so the merge makes a merge commit
    fixture "$1" "$2"
    echo other > "$1/other.txt"; git -C "$1" add other.txt; git -C "$1" commit -q -m "main moves on"
}
R="$TMP/tips"; L="tips-one"
merged_fixture "$R" "$L"
TIP="$(git -C "$R" rev-parse "session/$L")"
OUT_OK="$(merge "$R" "$L" --yes)"; RC_OK=$?
wait_for torn_down "$R" "$L"
HEAD_AFTER="$(git -C "$R" rev-parse HEAD)"; TSV="$R/.claude/merged-tips.tsv"
LINE="$(cat "$TSV" 2>/dev/null)"
if [ "$(count "$TSV")" = 1 ] && [ "$(printf '%s' "$LINE" | awk -F'\t' '{print NF}')" = 4 ] && [ "$(printf '%s' "$LINE" | cut -f1)" = "$L" ]; then
  pass "merged-tips: a clean merge adds exactly one line with four tab-separated fields, the label first"
else fail "merged-tips fields: $LINE"; fi
[ "$(printf '%s' "$LINE" | cut -f2)" = "$TIP" ] \
  && pass "merged-tips: field 2 is the branch tip read before the merge" || fail "merged-tips tip: $LINE vs $TIP"
[ "$(printf '%s' "$LINE" | cut -f3)" = "$HEAD_AFTER" ] && [ "$HEAD_AFTER" != "$TIP" ] \
  && pass "merged-tips: field 3 is the merge head read after the merge, a merge commit apart from the tip" || fail "merged-tips head: $LINE vs $HEAD_AFTER"
printf '%s' "$LINE" | cut -f4 | grep -Eq "$ISO" \
  && pass "merged-tips: field 4 is an ISO UTC time" || fail "merged-tips time: $LINE"
[ "$(count "$(log_of "$R")")" = 0 ] \
  && pass "merged-tips: a merge adds nothing to the failure log" || fail "merged-tips failure log: $(cat "$(log_of "$R")")"

# Fast-forward: the tip and the head are one sha.
R="$TMP/ff"; L="ff-one"
fixture "$R" "$L"
merge "$R" "$L" --yes >/dev/null; wait_for torn_down "$R" "$L"
LINE="$(cat "$R/.claude/merged-tips.tsv" 2>/dev/null)"
if [ -n "$LINE" ] && [ "$(printf '%s' "$LINE" | cut -f2)" = "$(printf '%s' "$LINE" | cut -f3)" ] \
   && [ "$(printf '%s' "$LINE" | cut -f2)" = "$(git -C "$R" rev-parse HEAD)" ]; then
  pass "merged-tips: a fast-forward merge stores two equal shas"
else fail "merged-tips fast-forward: $LINE"; fi

# merged-tips.tsv a directory: the merge's status and output do not change.
R="$TMP/tips"; L="tips-one"
merged_fixture "$R" "$L"
mkdir "$R/.claude/merged-tips.tsv"
OUT_DIR="$(merge "$R" "$L" --yes)"; RC_DIR=$?
wait_for torn_down "$R" "$L"
if [ "$RC_OK" = "$RC_DIR" ] && [ "$RC_OK" = 0 ] && [ "$OUT_OK" = "$OUT_DIR" ]; then
  pass "merged-tips: a merged-tips.tsv that is a directory leaves the merge's exit status and output as they were"
else fail "merged-tips directory: rc $RC_OK/$RC_DIR"; fi

# --teardown of a branch merged elsewhere stores nothing.
cat > "$STUB_BIN/gh" <<'STUB'
#!/bin/bash
while [ $# -gt 0 ]; do [ "$1" = "--head" ] && head="$2"; shift; done
[ -n "$STUB_PR_HEAD" ] && [ "$head" = "$STUB_PR_HEAD" ] && echo "$STUB_PR_OID"
exit 0
STUB
chmod +x "$STUB_BIN/gh"
R="$TMP/pr"; L="pr-merged"
fixture "$R" "$L"
git -C "$R" merge --squash "session/$L" >/dev/null 2>&1; git -C "$R" commit -q -m "squash $L"
echo "later edit" >> "$R/feature.txt"; git -C "$R" commit -q -am "later edit"
PRTIP="$(git -C "$R" rev-parse "session/$L")"
OUT="$(cd "$R" && PATH="$STUB_BIN:$PATH" STUB_PR_HEAD="session/$L" STUB_PR_OID="$PRTIP" "$MERGE_REVIEW" "$L" --teardown 2>&1)"; RC=$?
if [ "$RC" = 0 ] && ! git -C "$R" show-ref --verify --quiet "refs/heads/session/$L" && [ ! -e "$R/.claude/merged-tips.tsv" ]; then
  pass "merged-tips: a --teardown of a PR-merged label adds no line"
else fail "merged-tips teardown: rc $RC out: $OUT"; fi

exit "$FAIL"
