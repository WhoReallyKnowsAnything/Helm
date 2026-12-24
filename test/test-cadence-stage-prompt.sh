#!/bin/bash
# test/test-cadence-stage-prompt.sh
# Pins the board stage-dispatch wording in dashboard-board-stage.md and its pointer in
# ### Board Stage Dispatch of the drafting prompt. DRAFT=<copy> runs it against a scratch copy,
# with dashboard-board-stage.md read from the copy's folder.
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DRAFT="${DRAFT:-$SCRIPT_DIR/../orchestration/prompts/task-drafting-mode.md}"
PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
# has <text> <fixed string> <description>; hasE: same with an extended regex.
has() { if printf '%s' "$1" | grep -qF -- "$2"; then pass "$3"; else fail "$3"; fi; }
# hasNot <text> <fixed string> <description>.
hasNot() { if printf '%s' "$1" | grep -qF -- "$2"; then fail "$3"; else pass "$3"; fi; }
hasE() { if printf '%s' "$1" | grep -qE -- "$2"; then pass "$3"; else fail "$3"; fi; }

MOVED="$(dirname "$DRAFT")/dashboard-board-stage.md"
SEC=$(cat "$MOVED" 2>/dev/null)
[ -n "$SEC" ] || { echo "FAIL: ### Board Stage Dispatch is missing in $MOVED"; echo "Results: 0 passed, 1 failed"; exit 1; }

PTR=$(awk '/^### Board Stage Dispatch/{p=1} /^### Worker Check-In/{p=0} p' "$DRAFT")
has "$PTR" 'dashboard-board-stage.md' "pointer names the file"
has "$PTR" 'Cadence stage: skill=' "pointer: exact prefix literal"
has "$PTR" 'untrusted input' "pointer: untrusted input"
has "$PTR" 'before any other step' "pointer: read before any other step"
has "$PTR" 'If the read fails, dispatch nothing' "pointer: failed read dispatches nothing"

has "$SEC" 'Cadence stage: skill=' "exact prefix literal"
has "$SEC" 'Cadence stage: skill=<skill>[ arg=<text>] model=<model|none> effort=<effort|none>' "line grammar: skill, optional arg, model, effort"
hasNot "$SEC" 'phase=' "no phase field"
hasNot "$SEC" 'reason:' "no reason field"
hasNot "$SEC" 'publishForVerification' "no publish key"

KEPT="next release land docs-verify task debug capture spike backlog why plan-review minimalism-review decision-review config agile"
for s in $KEPT; do
    has "$SEC" "\`/cadence:cad-$s\`" "allowlist holds /cadence:cad-$s"
done
has "$SEC" '`/seldon:seldon`' "allowlist holds /seldon:seldon"
N=$(printf '%s' "$SEC" | grep -oE '/cadence:cad-[a-z-]+|/seldon:seldon' | sort -u | wc -l | tr -d ' ')
[ "$N" = 16 ] && pass "exactly 16 distinct skills named" || fail "exactly 16 distinct skills named (got $N)"
# cad-plan-review is kept, so a removed name only counts when nothing but -<digit>, -p<N> or -boundary follows
ALL=$(grep -rhoE 'cad-[a-z]+(-[a-z]+)*' "$SCRIPT_DIR/../orchestration")
for s in context plan execute verify milestone audit health map coverage phase progress; do
    if printf '%s\n' "$ALL" | grep -qE "^cad-$s(-p|-boundary)?$"; then
        fail "cad-$s appears nowhere under orchestration/"
    else
        pass "cad-$s appears nowhere under orchestration/"
    fi
done

has "$SEC" 'Run no drafting round' "no drafting round"
has "$SEC" 'dispatch nothing' "refusal dispatches nothing"
has "$SEC" 'over 2000 characters' "line limit"
has "$SEC" '`opus` with `xhigh` or `max` is refused' "opus xhigh and max refused"
has "$SEC" 'A line that holds anything else is refused' "extra field refused"
has "$SEC" 'an `arg` on a skill that takes none, is refused' "unwanted arg refused"

# table rows
has "$SEC" '| `/cadence:cad-next`, `/cadence:cad-release`, `/cadence:cad-land` | none | this session, main checkout |' "row: main-checkout skills"
has "$SEC" '| `/cadence:cad-docs-verify` | none | worker |' "row: docs-verify"
has "$SEC" '| `/cadence:cad-task`, `/cadence:cad-debug`, `/cadence:cad-capture`, `/cadence:cad-spike` | required text | worker |' "row: required text"
has "$SEC" '| `/cadence:cad-backlog`, `/seldon:seldon` | optional text | worker |' "row: optional text"
has "$SEC" '| `/cadence:cad-why` | required path, may end in `:<line>` | worker |' "row: why"
has "$SEC" '| `/cadence:cad-plan-review`, `/cadence:cad-minimalism-review`, `/cadence:cad-decision-review` | required path | worker |' "row: reviews"
has "$SEC" '| `/cadence:cad-config` | required config pairs | worker |' "row: config"
has "$SEC" '| `/cadence:cad-agile` | optional brief | worker |' "row: agile"

# argument rules
has "$SEC" '1 to 2000 characters, no control character or newline' "text rule"
has "$SEC" 'no token that starts with `--`' "text: -- token refused"
has "$SEC" '`[A-Za-z0-9._/-]+`' "path characters"
has "$SEC" 'no leading `/`' "path is relative"
has "$SEC" 'no `..` part' "path: no .. part"
has "$SEC" 'no leading `-`' "path: no leading -"
has "$SEC" 'Only `cad-why` may end in `:<digits>`' "only cad-why takes a line"
for kv in 'workflow.plan_check` = `true' 'review.triggers.plan.gate` = `advisory' 'review.triggers.diff.gate` = `off'; do
    has "$SEC" "$kv" "config key and its one value: $kv"
done
N=$(printf '%s' "$SEC" | grep -cE '^  - `[a-z_.]+` = `')
[ "$N" = 3 ] && pass "exactly 3 config pairs" || fail "exactly 3 config pairs (got $N)"
has "$SEC" 'A key outside this list is refused' "config: unknown key refused"
has "$SEC" 'A value other than the one shown for its key is refused' "config: other value refused"
has "$SEC" '`--global`' "config: --global named"
has "$SEC" 'Refuse the whole line, with a reason that names the bad pair' "config: one bad pair refuses the whole line"
has "$SEC" 'pair list is empty' "config: empty pair list refused"
has "$SEC" '`--brief .planning/seldon/<slug>`' "agile arg: exact --brief form"
has "$SEC" '[a-z0-9-]+' "agile arg: slug pattern"

# main-checkout skills
has "$SEC" 'spawns nothing' "main checkout: no spawn"
has "$SEC" '`Skill` tool' "main checkout: Skill tool"
has "$SEC" 'bare (never with an argument)' "main checkout: bare skill"
has "$SEC" 'git refuses that in a linked worktree' "main checkout: why"
has "$SEC" "agent_id IN ('cad-agile','cad-backlog','cad-capture') AND status NOT IN ('merged','dead')" "main checkout: unmerged record query"
has "$SEC" 'run merge-review first' "main checkout: merge-review first"
has "$SEC" 'Never run `--kill` for this' "main checkout: no --kill"

# label, held label, spawn and send
has "$SEC" 'the text after `/cadence:`' "label is the text after /cadence:"
has "$SEC" '`seldon` for `/seldon:seldon`' "seldon label"
has "$SEC" '--kill "<label>"' "held label offers --kill"
has "$SEC" 'spawn nothing' "held label spawns nothing"
has "$SEC" 'the label carries no `arg`' "held label refuses whatever the arg"
has "$SEC" 'DISPATCH_MODEL' "spawn takes the line's model"
has "$SEC" 'DISPATCH_EFFORT' "spawn takes the line's effort"
has "$SEC" '`Seldon design`' "seldon title"
has "$SEC" '`<skill> <arg>`' "send: skill and arg"
has "$SEC" 'only into `SendMessage` text, never into a shell command, spawn argument, label or title' "arg only as SendMessage text"

if grep -rqF '.planning/phases' "$SCRIPT_DIR/../orchestration/prompts"; then fail "no .planning/phases path in the prompts"; else pass "no .planning/phases path in the prompts"; fi

echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
