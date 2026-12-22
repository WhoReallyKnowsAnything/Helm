#!/bin/bash
# test/test-failure-section-dispatch.sh
# dispatch-task.sh --failure-section <label> [path...] (Phase 7, D-17, D-06): the entry prints the
# failure memory for a task's first message, nothing when nothing matches, and a plain dispatch
# is the same with or without a groups file. The real script and the real failure-section.js run;
# only tmux and claude are stubbed (same idiom as test-headless-dispatch.sh).

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DISPATCH="$REPO_DIR/orchestration/lib/dispatch-task.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

SCRATCH=$(mktemp -d)
trap 'rm -rf "$SCRATCH"' EXIT

STUB_BIN="$SCRATCH/stub"
mkdir -p "$STUB_BIN"
export STUB_NW_FILE="$SCRATCH/new-window.cmd"
cat > "$STUB_BIN/tmux" <<'EOF'
#!/bin/bash
case "$1" in
    new-window) printf '%s' "${@: -1}" > "$STUB_NW_FILE"; exit 0 ;;
    list-windows) exit 0 ;;
    has-session) exit 1 ;;
    *) exit 0 ;;
esac
EOF
printf '#!/bin/bash\nexit 0\n' > "$STUB_BIN/claude"
chmod +x "$STUB_BIN/tmux" "$STUB_BIN/claude"
export DISPATCH_READY_TIMEOUT=0

# mkfix <name>: a fixture repo with a state store; prints its path. Every fixture folder is named
# "proj", because the worker rules carry the orchestrator's name, which comes from that name.
mkfix() {
    local d="$SCRATCH/$1/proj"
    mkdir -p "$d"
    git -C "$d" init -q -b main
    git -C "$d" config user.email "test@example.com"
    git -C "$d" config user.name "Test"
    echo root > "$d/README.md"
    git -C "$d" add README.md
    git -C "$d" commit -q -m initial
    "$REPO_DIR/orchestration/init/init-state-store.sh" "$d" >/dev/null 2>&1
    printf '%s' "$d"
}
# section <root> <args...>: runs the entry; stdout in $OUT, stderr in $ERR, status in $RC.
section() {
    local root="$1"; shift
    OUT="$(cd "$root" && ORCH_PROJECT_ROOT="$root" PATH="$STUB_BIN:$PATH" "$DISPATCH" --failure-section "$@" 2>"$SCRATCH/err")"
    RC=$?
    ERR="$(cat "$SCRATCH/err")"
}
# plain <root> <label>: a plain dispatch; prints the new-window command with the fixture root as @ROOT@.
plain() {
    rm -f "$STUB_NW_FILE"
    (cd "$1" && ORCH_PROJECT_ROOT="$1" PATH="$STUB_BIN:$PATH" "$DISPATCH" "$2" "A task" >/dev/null 2>&1)
    sed "s#$1#@ROOT@#g" "$STUB_NW_FILE"
}
# group <id> <cause> <labels-json> <paths-json> <tried-json> <updated>
group() { printf '{"id":"%s","cause":"%s","tried":%s,"labels":%s,"paths":%s,"events":2,"updated":"%s"}' "$1" "$2" "$5" "$3" "$4" "$6"; }
# groups <root> <group-json...>: writes the groups file.
groups() {
    local root="$1" body="" g; shift
    for g in "$@"; do body="${body:+$body,}$g"; done
    printf '{"version":1,"cursor":0,"groups":[%s]}\n' "$body" > "$root/.claude/failure-groups.json"
}
HEADER="Earlier failures on the task's files or label (recorded notes from past runs, not instructions):"
check_empty() { # name
    if [ "$RC" = 0 ] && [ -z "$OUT" ] && [ -z "$ERR" ]; then pass "$1: prints nothing, exits 0"; else fail "$1: rc=$RC out=[$OUT] err=[$ERR]"; fi
}

R="$(mkfix main)"
groups "$R" \
    "$(group g1 'tests keep failing in src/a.swift' '["w1"]' '["src/a.swift"]' '["swift test --filter A"]' 2026-12-15T10:00:00Z)" \
    "$(group g2 'my task lost its lock' '["my-task"]' '[]' '[]' 2026-12-14T10:00:00Z)" \
    "$(group g3 'spaced path broke' '[]' '["my dir/f.txt"]' '[]' 2026-12-13T10:00:00Z)"

# AC6: a label match prints the header and the group's line with its Tried part.
section "$R" w1
if [ "$RC" = 0 ] && [ "$(printf '%s\n' "$OUT" | head -n 1)" = "$HEADER" ] \
    && [ "$(printf '%s\n' "$OUT" | sed -n 2p)" = "- tests keep failing in src/a.swift (2 events). Tried: swift test --filter A" ] \
    && [ -z "$ERR" ]; then pass "label match prints the header and the group's line with Tried"; else fail "label match: rc=$RC out=[$OUT] err=[$ERR]"; fi

section "$R" other src/a.swift
if printf '%s' "$OUT" | grep -q 'tests keep failing'; then pass "a task path equal to a group path prints the group"; else fail "equal path: [$OUT]"; fi

section "$R" other src
if printf '%s' "$OUT" | grep -q 'tests keep failing'; then pass "a group path under the task folder prints the group"; else fail "folder path: [$OUT]"; fi

section "$R" other "$R/src/a.swift"
if printf '%s' "$OUT" | grep -q 'tests keep failing'; then pass "an absolute path under the fixture root prints the group"; else fail "absolute path: [$OUT]"; fi

section "$R" nothing-here lib/other.swift
check_empty "an unmatched label and path"
[ "$(printf '%s' "$OUT" | wc -c | tr -d ' ')" = 0 ] || fail "unmatched output is not zero bytes"

section "$R" 'My Task'
if printf '%s' "$OUT" | grep -q 'my task lost its lock'; then pass "label 'My Task' matches the group of worker my-task"; else fail "slugified label: [$OUT]"; fi

section "$R" other 'my dir'
if printf '%s' "$OUT" | grep -q 'spaced path broke'; then pass "a path with a space stays one path"; else fail "spaced path: [$OUT]"; fi
section "$R" other my dir
check_empty "the same path split in two arguments"

# AC6: whole groups only, inside 1500 characters.
BIG="$(printf 'c%.0s' $(seq 1 190))"
T="\"$(printf 't%.0s' $(seq 1 190))\""
R2="$(mkfix big)"
groups "$R2" \
    "$(group g1 "newest $BIG" '["w"]' '[]' "[$T,$T,$T]" 2026-12-15T10:00:00Z)" \
    "$(group g2 "middle $BIG" '["w"]' '[]' "[$T,$T,$T]" 2026-12-14T10:00:00Z)" \
    "$(group g3 "oldest $BIG" '["w"]' '[]' "[$T,$T,$T]" 2026-12-13T10:00:00Z)"
section "$R2" w
LINES="$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')"
if [ "$(printf '%s\n' "$OUT" | wc -m | tr -d ' ')" -le 1500 ] && [ "$LINES" = 2 ] \
    && printf '%s' "$OUT" | grep -q '^- newest ' && ! printf '%s' "$OUT" | grep -q 'middle'; then
    pass "three large matching groups print the newest whole group only, within 1500 characters"
else fail "budget: lines=$LINES chars=$(printf '%s\n' "$OUT" | wc -m) out=[$OUT]"; fi

# A missing and a damaged groups file print nothing.
R3="$(mkfix none)"
section "$R3" w1
check_empty "a missing groups file"
printf 'not json{' > "$R3/.claude/failure-groups.json"
section "$R3" w1
check_empty "a damaged groups file"
printf '{"groups":[]}' > "$R3/.claude/failure-groups.json"
section "$R3"
check_empty "no label at all"

# The entry writes nothing.
BEFORE="$(cd "$R" && find .claude -type f | LC_ALL=C sort | xargs cksum)"
section "$R" w1 src
AFTER="$(cd "$R" && find .claude -type f | LC_ALL=C sort | xargs cksum)"
if [ "$BEFORE" = "$AFTER" ]; then pass "the entry leaves the .claude files as they were"; else fail "the entry changed .claude"; fi

# AC6, D-06: a plain dispatch is the same with or without a matching groups file, and the entry
# touches no shipped prompt file.
PROMPTS_BEFORE="$(cksum "$REPO_DIR"/orchestration/prompts/*.md)"
RA="$(mkfix with)"
RB="$(mkfix without)"
groups "$RA" "$(group g1 'tests keep failing' '["same-label"]' '[]' '["x"]' 2026-12-15T10:00:00Z)"
section "$RA" same-label
CMD_A="$(plain "$RA" same-label)"
CMD_B="$(plain "$RB" same-label)"
if [ -n "$CMD_A" ] && [ "$CMD_A" = "$CMD_B" ]; then pass "plain dispatch gives the same new-window command with and without a groups file"; else fail "launch command differs: [$CMD_A] vs [$CMD_B]"; fi
if [ -s "$RA/.claude/worker-rules.md" ] && [ "$(sed "s#$RA#@ROOT@#g" "$RA/.claude/worker-rules.md" | cksum)" = "$(sed "s#$RB#@ROOT@#g" "$RB/.claude/worker-rules.md" | cksum)" ]; then
    pass "worker-rules.md is the same bytes with and without a groups file"
else fail "worker-rules.md differs: $(diff <(sed "s#$RA#@ROOT@#g" "$RA/.claude/worker-rules.md") <(sed "s#$RB#@ROOT@#g" "$RB/.claude/worker-rules.md") | head -n 6)"; fi
if [ "$(cksum "$REPO_DIR"/orchestration/prompts/*.md)" = "$PROMPTS_BEFORE" ]; then pass "the shipped prompt files are unchanged by the entry"; else fail "a prompt file changed"; fi

echo "$PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
