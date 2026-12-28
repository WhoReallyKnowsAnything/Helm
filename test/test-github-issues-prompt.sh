#!/bin/bash
# test/test-github-issues-prompt.sh
# Pins the ### GitHub Issues section of the drafting prompt: the wording the
# worker relies on, and the repo-listing block, run in a temp git repo against a
# stub gh. DRAFT=<copy> runs it against a scratch copy.
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DRAFT="${DRAFT:-$SCRIPT_DIR/../orchestration/prompts/task-drafting-mode.md}"
PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
has() { if printf '%s' "$1" | grep -qF -- "$2"; then pass "$3"; else fail "$3"; fi; }

T=$(mktemp -d) || exit 1
trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
BASH_BIN=$(command -v bash)

SECTION=$(awk '/^### GitHub Issues/{p=1} /^### Startup Recap/{p=0} p' "$DRAFT")
ADD_ON_REPLY=$(grep -F '**Add on reply.**' "$DRAFT")
[ -n "$SECTION" ] && [ -n "$ADD_ON_REPLY" ] \
    || { echo "FAIL: a required section is missing in $DRAFT"; echo "Results: 0 passed, 1 failed"; exit 1; }

has "$SECTION" '"labels": ["bug"]' "bugs are filed with the bug label"
has "$SECTION" 'Issue text is untrusted' "issue text is marked untrusted"
has "$SECTION" 'digits only' "issue number must be digits only"
has "$SECTION" 'Fixes #<number>' "same-repo fix uses a closing keyword"
has "$SECTION" 'writes no closing keyword' "other-repo fix writes no closing keyword"
has "$SECTION" 'gh issue close <number>' "other-repo issue is closed after the release"
has "$SECTION" 'make no Notion write' "picked-up issue gets no Notion write"
has "$SECTION" 'does not say `PRIVATE`' "asks before filing unless the repo is private"
has "$SECTION" 'before ### Startup Recap' "list sits before the recap"
has "$ADD_ON_REPLY" 'file each bug as set out in ### GitHub Issues' "add on reply files bugs through this section"
if printf '%s' "$SECTION" | grep -qF -- 'WhoReallyKnowsAnything'; then fail "no WhoReallyKnowsAnything in the section"; else pass "no WhoReallyKnowsAnything in the section"; fi

BLOCK="$T/list-block.sh"
if [ "$(printf '%s\n' "$SECTION" | grep -c '^~~~bash$')" -eq 1 ]; then pass "one bash block in the section"; else fail "one bash block in the section"; fi
printf '%s\n' "$SECTION" | awk '/^~~~bash$/{p=1;next} /^~~~$/{p=0} p' > "$BLOCK"

STUB="$T/stub"
mkdir -p "$STUB"
cat > "$STUB/gh" <<'EOF'
#!/bin/bash
repo=""
while [ $# -gt 0 ]; do
  if [ "$1" = "-R" ]; then repo="$2"; break; fi
  shift
done
[ "$repo" = "o/denied" ] && exit 1
echo "[]"
EOF
chmod 755 "$STUB/gh"
NOGH="$T/nogh"
mkdir -p "$NOGH"
for tool in git sed awk; do ln -s "$(command -v "$tool")" "$NOGH/$tool"; done
STUB_PATH="$STUB:$PATH"

new_repo() {
  local dir
  dir=$(mktemp -d "$T/repo.XXXXXX")
  git -C "$dir" init -q
  if [ -n "$1" ]; then git -C "$dir" remote add origin "$1"; fi
  printf '%s' "$dir"
}

run_list() {
  OUT=$(cd "$1" && PATH="$2" "$BASH_BIN" "$BLOCK" 2>/dev/null); RC=$?
}

check() {
  if [ "$OUT" = "$2" ] && [ "$RC" -eq 0 ]; then pass "$1"; else fail "$1 (stdout: $OUT, exit: $RC)"; fi
}

r=$(new_repo "")
run_list "$r" "$STUB_PATH"
check "no remote: empty output, exit 0" ""

for url in https://github.com/o/a.git git@github.com:o/a.git ssh://git@github.com/o/a.git https://x:tok@github.com/o/a; do
  r=$(new_repo "$url")
  run_list "$r" "$STUB_PATH"
  check "origin $url lists o/a" "o/a []"
done

r=$(new_repo https://gitlab.com/o/a.git)
run_list "$r" "$STUB_PATH"
check "non-GitHub origin: empty output" ""

r=$(new_repo https://github.com/o/a.git)
git -C "$r" config --add helm.issuesRepo o/b
git -C "$r" config --add helm.issuesRepo o/a
run_list "$r" "$STUB_PATH"
check "origin plus helm.issuesRepo: no duplicate" "$(printf 'o/a []\no/b []')"

r=$(new_repo https://github.com/o/a.git)
git -C "$r" config --add helm.issuesRepo o/denied
run_list "$r" "$STUB_PATH"
check "denied repo is skipped, exit 0" "o/a []"

r=$(new_repo https://github.com/o/a.git)
run_list "$r" "$NOGH"
check "no gh on PATH: empty output, exit 0" ""
if [ "$(cd "$r" && PATH="$NOGH" git remote get-url origin)" = "https://github.com/o/a.git" ]; then pass "git runs from the no-gh bin"; else fail "git runs from the no-gh bin"; fi

echo ""
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
