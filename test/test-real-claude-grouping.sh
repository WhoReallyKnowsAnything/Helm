#!/bin/bash
# test/test-real-claude-grouping.sh
# Real-claude proof for the failure grouping call (Phase 7, plan 4, task 3: D-14, D-15, AC5 machine half).
# Skips unless ORCH_REAL_CLAUDE=1. Runs orchestration/lib/failure-group.sh once against the real
# claude in a fixture project, and checks what no stub can show: the result shape the helper reads,
# that the model id behind the `haiku` alias is a key of orchestration/price-table.json (the runner
# writes no cost line for an unpriced model, so a miss here means a human adds that id's entry),
# and that the cost line it writes is computable. Never touches a tmux server. Synthetic data only.

set -u
if [ "${ORCH_REAL_CLAUDE:-}" != 1 ]; then echo "SKIP: set ORCH_REAL_CLAUDE=1 to run real claude"; exit 0; fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
command -v claude >/dev/null && command -v jq >/dev/null && command -v node >/dev/null && command -v sqlite3 >/dev/null \
    || { echo "FAIL: claude, jq, node and sqlite3 are required"; exit 1; }

FAILS=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }

SCRATCH="$(mktemp -d /tmp/rcg.XXXXXX)" || exit 1
trap 'rm -rf "$SCRATCH"' EXIT
LABEL="rcg-worker"

R="$(cd "$SCRATCH" && mkdir -p proj && cd proj && pwd -P)"
git -C "$R" init -q -b main
git -C "$R" config user.email t@example.com
git -C "$R" config user.name Test
echo root > "$R/README.md"
git -C "$R" add README.md && git -C "$R" commit -q -m init
"$REPO_DIR/orchestration/init/init-state-store.sh" "$R" >/dev/null 2>&1
sqlite3 "$R/.claude/session-state.db" "INSERT INTO sessions (agent_id, worktree_path, status) VALUES ('$LABEL', '$R/.claude/worktrees/$LABEL', 'running');"
mkdir -p "$R/.claude/sessions/$LABEL"
OUT="$R/.claude/sessions/$LABEL/out.jsonl"
echo '{"type":"system","subtype":"init","model":"claude-sonnet-5-5"}' > "$OUT" # no result yet: the total below is the call's alone
LOG="$R/.claude/failure-log.jsonl"
cat > "$LOG" <<'EOF'
{"kind":"failed test","detail":"npm test failed: Cannot find module 'left-pad' in src/parse.js","path":"src/parse.js","worker":"rcg-worker","time":"2026-12-15T00:00:00Z","source":"test-failure","tried":"reinstalled dependencies"}
{"kind":"failed test","detail":"npm test failed again: Cannot find module 'left-pad' in src/format.js","path":"src/format.js","worker":"rcg-worker","time":"2026-12-15T00:01:00Z","source":"test-failure"}
{"kind":"killed worker","detail":"worker killed and re-dispatched: ran out of time","path":null,"worker":"rcg-worker","time":"2026-12-15T00:02:00Z","source":"dispatch"}
EOF

# A claude on PATH that runs the real one and keeps a copy of its stdout, so the call's own
# total_cost_usd can be shown to the human. The runner scrubs the environment but keeps PATH.
REAL_CLAUDE="$(command -v claude)"
mkdir -p "$SCRATCH/bin"
cat > "$SCRATCH/bin/claude" <<EOF
#!/bin/bash
"$REAL_CLAUDE" "\$@" | tee "$SCRATCH/call-result.json"
exit "\${PIPESTATUS[0]}"
EOF
chmod +x "$SCRATCH/bin/claude"

PATH="$SCRATCH/bin:$PATH" bash "$REPO_DIR/orchestration/lib/failure-group.sh" "$R" "$LABEL" >/dev/null 2>"$SCRATCH/stderr"
rc=$?
[ "$rc" -eq 0 ] && pass "the runner exits 0" || fail "the runner exited $rc"

GROUPS_FILE="$R/.claude/failure-groups.json"
LOG_SIZE="$(wc -c < "$LOG" | tr -d ' ')"
if jq -e '(.groups | length) >= 1 and all(.groups[]; (.cause | gsub("\\s"; "") | length) > 0)' "$GROUPS_FILE" >/dev/null 2>&1 \
    && [ "$(jq -r .cursor "$GROUPS_FILE" 2>/dev/null)" = "$LOG_SIZE" ]; then
    pass "the groups file holds at least one group with a cause, and its cursor is the log's size"
else
    fail "no usable groups file (result shape or answer unusable): $(head -c 300 "$SCRATCH/stderr")"
fi

COST="$(tail -n 1 "$OUT")"
MODEL="$(printf '%s' "$COST" | jq -r 'select(.type == "helm_cost") | .model' 2>/dev/null)"
if [ -z "$MODEL" ]; then
    CALLED="$(jq -r '.modelUsage | keys | join(",")' "$SCRATCH/call-result.json" 2>/dev/null)"
    fail "no cost line in the out log: the call reported model id '${CALLED:-unknown}', which orchestration/price-table.json does not list; a human must add that id's entry"
elif jq -e --arg m "$MODEL" '.models | has($m)' "$REPO_DIR/orchestration/price-table.json" >/dev/null \
    && [ "$(printf '%s' "$COST" | jq '.usage.inputTokens > 0 and .usage.outputTokens > 0')" = true ]; then
    pass "the cost line names '$MODEL', a key of the price table, with positive token usage"
else
    fail "cost line is not priced or has no usage: $COST"
fi

TOTALS="$(node "$REPO_DIR/orchestration/lib/session-spend.js" totals "$OUT" 2>/dev/null)"
if [ "$(printf '%s' "$TOTALS" | jq '.computable == true and .totalUsd > 0' 2>/dev/null)" = true ]; then
    pass "session-spend computes the out log: totalUsd $(printf '%s' "$TOTALS" | jq .totalUsd)"
else
    fail "the out log is not computable above zero: $TOTALS"
fi

echo "HUMAN-VERIFY: the call reported total_cost_usd $(jq -r '.total_cost_usd' "$SCRATCH/call-result.json" 2>/dev/null); Helm priced it at $(printf '%s' "$TOTALS" | jq -r .totalUsd 2>/dev/null) from the price table. Confirm they are within a few percent, then Task 4 may wire the runner."

[ $FAILS -eq 0 ]
