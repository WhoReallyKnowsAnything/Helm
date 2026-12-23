#!/bin/bash
# test/test-git-approval-gate.sh
# Table test for the gate's op matching: which commands are held ("ask") and
# which pass straight through. Runs the real hook with a non-worker cwd, so a
# held op shows as the native "ask" decision. Plain bash, no framework.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$SCRIPT_DIR/../orchestration/hooks/git-approval-gate.sh"

# Stub osascript first on PATH so deadline denials never post real notifications,
# and drop any ntfy topic so no phone push leaves a test run.
unset APPROVAL_NTFY_TOPIC_URL
STUB_BIN="$(mktemp -d)"
printf '#!/bin/bash\nexit 0\n' > "$STUB_BIN/osascript"
chmod +x "$STUB_BIN/osascript"
export PATH="$STUB_BIN:$PATH"

PASS_COUNT=0
FAIL_COUNT=0

# run_hook command [cwd]: prints the hook's stdout for a Bash PreToolUse payload.
# GATE_TEST_TOOL overrides tool_name ("-" omits it).
run_hook() {
    node -e 'const o={tool_name:process.env.GATE_TEST_TOOL||"Bash",tool_use_id:"toolu_test",cwd:process.argv[2],tool_input:{command:process.argv[1]}};if(o.tool_name==="-")delete o.tool_name;process.stdout.write(JSON.stringify(o))' "$1" "${2:-/tmp}" \
        | "$HOOK" 2>/dev/null
}

# expect held|pass command [cwd]
expect() {
    local want=$1 cmd=$2 out got
    out=$(run_hook "$cmd" "${3:-/tmp}")
    case "$out" in
        '')                  got=pass ;;
        *'"ask"'*)           got=held ;;
        *'--no-verify'*)     got=blocked ;;
        *)                   got="other:$out" ;;
    esac
    if [[ "$got" == "$want" ]]; then
        echo "PASS: $want <- $cmd"; PASS_COUNT=$((PASS_COUNT + 1))
    else
        echo "FAIL: want $want, got $got <- $cmd"; FAIL_COUNT=$((FAIL_COUNT + 1))
    fi
}

# Pass straight through: "push" or "commit" is not the git subcommand.
expect pass 'git stash push'
expect pass 'git stash push -m "x"'
expect pass 'git log --grep push'
expect pass 'git log --grep=commit'
expect pass 'git show HEAD:commit.txt'
expect pass 'git branch --contains abc123'
expect pass 'git -C "/path with space" status'
expect pass 'echo "git stash push"'
expect pass 'git status && git stash push -m wip'
expect pass 'ls'

# Commits pass: only push and pr create are held.
expect pass 'git commit -m x'
expect pass 'git -c key=val commit -m x'
expect pass 'git --no-pager commit'
expect pass 'git --git-dir /x/.git --work-tree /x commit'
expect pass 'git commit -am "fix push"'
expect pass 'node gsd-tools.cjs query commit msg'
expect pass 'gsd_run query commit msg'

# Held: a push or pr create, alone or beside a commit.
expect held 'git commit -m x && git push'
expect held 'git push && git commit -m x'
expect held 'git commit -m x; gh pr create --title x'
expect held 'bash -c "git commit -m x; git push"'
expect held 'git push'
expect held 'git push origin main'
expect held 'git push origin --delete x'
expect held 'git push --delete origin x'
expect held 'git push -d origin x'
expect held 'git push origin :x'
expect held 'git push origin --delete uat-scratch-p2'
expect held 'git -C /some/dir push'
expect held 'git -C "/path with space" push'
expect held 'git -P --git-dir=/x/.git push'
expect held 'cd x && git push'
expect held 'git status; git push'
expect held 'git log | git push'
expect held '/usr/bin/git push'
expect held 'bash -c "git push"'
expect held 'echo "$(git push)"'
expect held 'git $SUB'
expect held 'git -c alias.p=push p'
expect held 'gh pr create --title x'

# --no-verify block is unchanged.
expect blocked 'git commit --no-verify -m x'

# Cadence >= 4.5 in a Cadence project: its git-guard already asks on gh pr create,
# so the gate stays out of the way. git push is held everywhere.
TMP_ROOT=$(mktemp -d)
trap 'rm -rf "$TMP_ROOT" "$STUB_BIN"' EXIT
mkdir -p "$TMP_ROOT/proj/.planning" "$TMP_ROOT/proj/sub/deep" "$TMP_ROOT/bare"

GATE_CADENCE_VERSION=4.5.1 expect pass 'gh pr create --title x' "$TMP_ROOT/proj"
GATE_CADENCE_VERSION=4.5.1 expect held 'git push' "$TMP_ROOT/proj"
GATE_CADENCE_VERSION=4.5.1 expect held 'git push && gh pr create --title x' "$TMP_ROOT/proj"
GATE_CADENCE_VERSION=4.5.1 expect pass 'gh pr create --title x' "$TMP_ROOT/proj/sub/deep"
GATE_CADENCE_VERSION=4.10.0 expect pass 'gh pr create --title x' "$TMP_ROOT/proj"
GATE_CADENCE_VERSION=5.0.0 expect pass 'gh pr create --title x' "$TMP_ROOT/proj"
GATE_CADENCE_VERSION=4.4.4 expect held 'gh pr create --title x' "$TMP_ROOT/proj"
GATE_CADENCE_VERSION=4.4.4 expect held 'git push' "$TMP_ROOT/proj"
GATE_CADENCE_VERSION=garbage expect held 'gh pr create --title x' "$TMP_ROOT/proj"
GATE_CADENCE_VERSION=4.5.1 expect held 'gh pr create --title x' "$TMP_ROOT/bare"
GATE_CADENCE_VERSION=4.5.1 expect held 'git push' "$TMP_ROOT/bare"

# Cadence git-guard is registered on the Bash matcher only: any other tool_name
# (ctx_shell) or a missing one keeps the hold.
GATE_TEST_TOOL=mcp__lean-ctx__ctx_shell GATE_CADENCE_VERSION=4.5.1 expect held 'gh pr create --title x' "$TMP_ROOT/proj"
GATE_TEST_TOOL=- GATE_CADENCE_VERSION=4.5.1 expect held 'gh pr create --title x' "$TMP_ROOT/proj"
GATE_TEST_TOOL=Bash GATE_CADENCE_VERSION=4.5.1 expect pass 'gh pr create --title x' "$TMP_ROOT/proj"

# gh pr merge is held like gh pr create; only `merge` is added (view/list pass).
expect held 'gh pr merge 5 --squash'
expect held 'gh -R owner/repo pr merge 5'
expect held 'gh pr merge'
expect pass 'gh pr view 5'
expect pass 'gh pr list'
expect pass 'gh pr checkout 5'
expect held 'gh pr merge 5' "$TMP_ROOT/bare"
GATE_TEST_TOOL=mcp__lean-ctx__ctx_shell GATE_CADENCE_VERSION=4.5.1 expect held 'gh pr merge 5 --squash' "$TMP_ROOT/proj"
GATE_CADENCE_VERSION=4.5.1 expect held 'gh pr merge 5 --squash' "$TMP_ROOT/bare"
GATE_CADENCE_VERSION=4.5.1 expect pass 'gh pr merge 5 --squash' "$TMP_ROOT/proj"
GATE_CADENCE_VERSION=4.4.4 expect held 'gh pr merge 5 --squash' "$TMP_ROOT/proj"
GATE_CADENCE_VERSION=4.5.1 expect held 'git push && gh pr merge 5' "$TMP_ROOT/proj"

# A worker row in every state: a live worker is held (denied at the deadline here),
# never given a bare ask that its auto permission mode can pass unseen. `done` is
# the state a worker is in after --mark-done while it still runs tools (the
# cad-verify-p2 gap). merged and dead rows mean no worker process: plain ask.
# shellcheck disable=SC1091
source "$SCRIPT_DIR/../orchestration/lib/session-state.sh"
WROOT="$TMP_ROOT/wrepo"
git init -q "$WROOT" && git -C "$WROOT" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
mkdir -p "$WROOT/.claude/worktrees"
bash "$SCRIPT_DIR/../orchestration/init/init-state-store.sh" "$WROOT" >/dev/null 2>&1
for st in running blocked stalled done merged dead; do
    git -C "$WROOT" worktree add -q "$WROOT/.claude/worktrees/w-$st" -b "w-$st" 2>/dev/null
    (cd "$WROOT" && session_state_write "w-$st" "$WROOT/.claude/worktrees/w-$st" "$st" >/dev/null)
done
expect_worker() {
    local want=$1 st=$2 out got
    # The hook runs with the worker's own process cwd, which the db lookup relies on.
    out=$(cd "$WROOT/.claude/worktrees/w-$st" && APPROVAL_GATE_DEADLINE_SECS=1 run_hook 'git push origin --delete uat-scratch-p2' "$WROOT/.claude/worktrees/w-$st")
    case "$out" in
        *'"ask"'*)  got=ask ;;
        *'"deny"'*) got=deny ;;
        *)          got="other:$out" ;;
    esac
    if [[ "$got" == "$want" ]]; then
        echo "PASS: worker $st -> $want"; PASS_COUNT=$((PASS_COUNT + 1))
    else
        echo "FAIL: worker $st want $want, got $got"; FAIL_COUNT=$((FAIL_COUNT + 1))
    fi
}
git -C "$WROOT" worktree add -q "$WROOT/.claude/worktrees/w-norow" -b w-norow 2>/dev/null
# A second repo with no state db at all (unreadable or missing db).
NODB="$TMP_ROOT/nodb"
git init -q "$NODB" && git -C "$NODB" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
mkdir -p "$NODB/.claude/worktrees"
git -C "$NODB" worktree add -q "$NODB/.claude/worktrees/w-nodb" -b w-nodb 2>/dev/null
expect_worker_at() {
    local want=$1 dir=$2 out got
    out=$(cd "$dir" && APPROVAL_GATE_DEADLINE_SECS=1 run_hook 'git push origin --delete uat-scratch-p2' "$dir")
    case "$out" in
        *'"ask"'*)  got=ask ;;
        *'"deny"'*) got=deny ;;
        *)          got="other:$out" ;;
    esac
    if [[ "$got" == "$want" ]]; then
        echo "PASS: worker cwd ${dir##*/} -> $want"; PASS_COUNT=$((PASS_COUNT + 1))
    else
        echo "FAIL: worker cwd ${dir##*/} want $want, got $got"; FAIL_COUNT=$((FAIL_COUNT + 1))
    fi
}
# Any worker worktree cwd is denied when no hold can be made: workers run with
# --permission-mode auto, so a plain ask passes unseen. Non-worker cwds keep the ask.
for st in running blocked stalled done merged dead; do expect_worker deny "$st"; done
expect_worker_at deny "$WROOT/.claude/worktrees/w-norow"
expect_worker_at deny "$NODB/.claude/worktrees/w-nodb"
expect_worker_at ask "$WROOT"

# expect_hold_waited label cmd hook-cwd payload-cwd [tool]: the hook runs from
# hook-cwd and the payload names payload-cwd; the op must be held for a live worker
# and denied at the 1 s deadline for want of a band decision. The fail-safe deny
# for a worktree without a worker row prints a different reason, so match the text.
expect_hold_waited() {
    local label=$1 cmd=$2 hcwd=$3 pcwd=$4 tool=${5:-Bash} out
    out=$(cd "$hcwd" && GATE_TEST_TOOL=$tool APPROVAL_GATE_DEADLINE_SECS=1 run_hook "$cmd" "$pcwd")
    if [[ "$out" == *'"deny"'*'no band decision'* ]]; then
        echo "PASS: $label"; PASS_COUNT=$((PASS_COUNT + 1))
    else
        echo "FAIL: $label, got: $out"; FAIL_COUNT=$((FAIL_COUNT + 1))
    fi
}

# G4: a worker whose payload cwd is a nested git repo inside its worktree, with
# the hook started from a directory outside any repo, is still found and held.
git init -q "$WROOT/.claude/worktrees/w-running/nested"
expect_hold_waited "worker in a nested repo, hook cwd outside any repo -> held" \
    'git push' "$TMP_ROOT/bare" "$WROOT/.claude/worktrees/w-running/nested"

# G2: in a Cadence 4.5+ project a live worker's gh pr create and gh pr merge reach
# the Helm hold on both tools, ahead of the Cadence skip. A merged worker keeps
# the skip (no output), and a non-worker in the same project is untouched.
mkdir -p "$WROOT/.planning"
export GATE_CADENCE_VERSION=4.5.1
for tool in Bash mcp__lean-ctx__ctx_shell; do
    for cmd in 'gh pr create --title x' 'gh pr merge 5'; do
        expect_hold_waited "running worker, $tool, $cmd, Cadence 4.5.1 -> held" \
            "$cmd" "$WROOT/.claude/worktrees/w-running" "$WROOT/.claude/worktrees/w-running" "$tool"
    done
done
for cmd in 'gh pr create --title x' 'gh pr merge 5'; do
    expect pass "$cmd" "$WROOT/.claude/worktrees/w-merged"
    expect pass "$cmd" "$TMP_ROOT/proj"
done
unset GATE_CADENCE_VERSION

# G3: shell text cannot be fully parsed, so these forms are accepted gaps (review
# G3, D-05). The gate matches a literal git or gh subcommand, so each of these
# passes with no output, except a literal eval of the command text, which is held.
expect pass 'git send-pack origin main'
expect pass 'git subtree push --prefix=a origin main'
expect pass 'gh api repos/o/r/pulls -X POST -f title=x'
expect pass 'G=git; $G push'
expect pass '"$(which git)" push'
expect pass 'echo Z2l0IHB1c2g= | base64 -d | sh'
expect held 'eval "git push"'

# D-17: git push and gh pr create are held on both tool names, no Cadence version.
for tool in Bash mcp__lean-ctx__ctx_shell; do
    GATE_TEST_TOOL=$tool expect held 'git push'
    GATE_TEST_TOOL=$tool expect held 'rtk git push'
    GATE_TEST_TOOL=$tool expect held 'gh pr create --title x'
done

echo "---"
echo "$PASS_COUNT passed, $FAIL_COUNT failed"
[[ $FAIL_COUNT -eq 0 ]]
