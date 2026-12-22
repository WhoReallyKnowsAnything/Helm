#!/bin/bash
# test/test-state-store-schema.sh
# D-06: new session databases no longer create the five legacy columns, an
# existing database keeps them, and the two list readers (launch sweep,
# merge-review listing) run clean against a database without them.
# Fixture repos live under /tmp; a stub tmux first on PATH keeps the sweep off
# any real tmux server. Plain bash, no framework.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
INIT="$REPO_ROOT/orchestration/init/init-state-store.sh"
DISPATCH="$REPO_ROOT/orchestration/lib/dispatch-task.sh"
MERGE_REVIEW="$REPO_ROOT/orchestration/merge-review.sh"
LEGACY_COLS="retry_count pending_operation nomatch_strikes op_seq iterm_session_id"

FAILS=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }

SCRATCH="$(mktemp -d /tmp/sss.XXXXXX)" || exit 1
trap 'cd /; rm -rf "$SCRATCH"' EXIT
mkdir -p "$SCRATCH/stub"
printf '#!/bin/bash\nexit 1\n' >"$SCRATCH/stub/tmux"
chmod +x "$SCRATCH/stub/tmux"
export PATH="$SCRATCH/stub:$PATH"
export HOME="$SCRATCH/home"
mkdir -p "$HOME"
unset TMUX TMUX_PANE

new_repo() {
    local d="$SCRATCH/$1"
    mkdir -p "$d"
    git -C "$d" init -q
    git -C "$d" config user.email "test@example.com"
    git -C "$d" config user.name "test"
    echo seed > "$d/seed.txt"
    git -C "$d" add seed.txt
    git -C "$d" commit -qm "seed"
    echo "$d"
}
cols_of() { sqlite3 "$1/.claude/session-state.db" "PRAGMA table_info(sessions);" | cut -d'|' -f2; }

# 1. a fresh database has none of the five legacy columns
R_FRESH="$(new_repo fresh)"
"$INIT" "$R_FRESH" >/dev/null 2>&1
FRESH_COLS="$(cols_of "$R_FRESH")"
found=""
for c in $LEGACY_COLS; do echo "$FRESH_COLS" | grep -qx "$c" && found="$found $c"; done
if [[ -z "$found" ]] && echo "$FRESH_COLS" | grep -qx task_title; then
    pass "fresh database has none of the five legacy columns"
else
    fail "fresh database columns wrong (legacy present:${found:- none}; got: $(echo "$FRESH_COLS" | tr '\n' ' '))"
fi

# 2. an existing database keeps its legacy columns; a second init exits 0
R_OLD="$(new_repo old)"
mkdir -p "$R_OLD/.claude"
sqlite3 "$R_OLD/.claude/session-state.db" "
CREATE TABLE sessions (
    agent_id TEXT PRIMARY KEY,
    worktree_path TEXT NOT NULL UNIQUE,
    status TEXT NOT NULL CHECK(status IN ('running','blocked','done','merged','stalled','dead')),
    retry_count INTEGER NOT NULL DEFAULT 0,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    pid INTEGER,
    last_activity_at DATETIME,
    iterm_session_id TEXT,
    pending_operation TEXT,
    task_title TEXT,
    nomatch_strikes INTEGER NOT NULL DEFAULT 0,
    op_seq INTEGER NOT NULL DEFAULT 0
);"
"$INIT" "$R_OLD" >/dev/null 2>&1; RUN1=$?
"$INIT" "$R_OLD" >/dev/null 2>&1; RUN2=$?
OLD_COLS="$(cols_of "$R_OLD")"
missing=""
for c in $LEGACY_COLS; do echo "$OLD_COLS" | grep -qx "$c" || missing="$missing $c"; done
if [[ "$RUN1" -eq 0 && "$RUN2" -eq 0 && -z "$missing" ]]; then
    pass "existing database keeps all five legacy columns across two init runs"
else
    fail "existing database changed (run1=$RUN1 run2=$RUN2 missing:${missing:- none})"
fi

# 3. launch sweep on a fresh database: no column error, stale blocked row resumed
sqlite3 "$R_FRESH/.claude/session-state.db" "INSERT INTO sessions (agent_id, worktree_path, status) VALUES ('sss-blocked', '/tmp/sss-blocked', 'blocked');"
SWEEP_ERR="$(ORCH_PROJECT_ROOT="$R_FRESH" "$DISPATCH" --launch-sweep 2>&1 >/dev/null)"; SWEEP_RC=$?
SWEEP_STATUS="$(sqlite3 "$R_FRESH/.claude/session-state.db" "SELECT status FROM sessions WHERE agent_id = 'sss-blocked';")"
if [[ "$SWEEP_RC" -eq 0 && "$SWEEP_STATUS" == running ]] && ! grep -qi 'no such column' <<<"$SWEEP_ERR"; then
    pass "launch sweep on a fresh database exits 0, resumes the blocked row, no column error"
else
    fail "launch sweep rc=$SWEEP_RC status='$SWEEP_STATUS' stderr: $(head -c 200 <<<"$SWEEP_ERR")"
fi

# 4. merge-review listing on a fresh database: lists the row, no column error
LIST_OUT="$(cd "$R_FRESH" && "$MERGE_REVIEW" 2>&1)"; LIST_RC=$?
if [[ "$LIST_RC" -eq 0 ]] && grep -q 'sss-blocked' <<<"$LIST_OUT" && ! grep -qi 'no such column' <<<"$LIST_OUT"; then
    pass "merge-review listing on a fresh database exits 0 and lists the row"
else
    fail "merge-review listing rc=$LIST_RC output: $(head -c 300 <<<"$LIST_OUT")"
fi

# 5. cap_usd column and project_cap table on a fresh database; the cap column
#    is nullable (a plain row insert leaves it null) and the table holds one row
DB_FRESH="$R_FRESH/.claude/session-state.db"
if cols_of "$R_FRESH" | grep -qx cap_usd \
   && sqlite3 "$DB_FRESH" "SELECT name FROM sqlite_master WHERE name='project_cap';" | grep -qx project_cap \
   && [[ -z "$(sqlite3 "$DB_FRESH" "SELECT cap_usd FROM sessions WHERE agent_id='sss-blocked';")" ]]; then
    pass "fresh database has a nullable cap_usd column and the project_cap table"
else
    fail "fresh database lacks cap_usd or project_cap"
fi

# 6. project_cap admits exactly one row
sqlite3 "$DB_FRESH" "INSERT INTO project_cap (id, cap_usd) VALUES (1, 20);" 2>/dev/null; ONE_RC=$?
sqlite3 "$DB_FRESH" "INSERT INTO project_cap (id, cap_usd) VALUES (2, 30);" 2>/dev/null; TWO_RC=$?
ROWS="$(sqlite3 "$DB_FRESH" "SELECT count(*) FROM project_cap;")"
if [[ "$ONE_RC" -eq 0 && "$TWO_RC" -ne 0 && "$ROWS" -eq 1 ]]; then
    pass "project_cap refuses a second row"
else
    fail "project_cap rows=$ROWS first_rc=$ONE_RC second_rc=$TWO_RC"
fi

# 7. a database from before the cap schema gains cap_usd and project_cap, keeps
#    its rows, and a second init changes nothing
R_PRE="$(new_repo precap)"
mkdir -p "$R_PRE/.claude"
sqlite3 "$R_PRE/.claude/session-state.db" "
CREATE TABLE sessions (
    agent_id TEXT PRIMARY KEY,
    worktree_path TEXT NOT NULL UNIQUE,
    status TEXT NOT NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    task_title TEXT
);
INSERT INTO sessions (agent_id, worktree_path, status) VALUES ('pre-row', '/tmp/pre-row', 'running');"
"$INIT" "$R_PRE" >/dev/null 2>&1; PRE1=$?
"$INIT" "$R_PRE" >/dev/null 2>&1; PRE2=$?
DB_PRE="$R_PRE/.claude/session-state.db"
if [[ "$PRE1" -eq 0 && "$PRE2" -eq 0 ]] && cols_of "$R_PRE" | grep -qx cap_usd \
   && sqlite3 "$DB_PRE" "SELECT name FROM sqlite_master WHERE name='project_cap';" | grep -qx project_cap \
   && [[ "$(sqlite3 "$DB_PRE" "SELECT status FROM sessions WHERE agent_id='pre-row';")" == running ]]; then
    pass "older database gains cap_usd and project_cap, keeps its row, init twice is harmless"
else
    fail "older database upgrade failed (run1=$PRE1 run2=$PRE2)"
fi

echo ""
[[ "$FAILS" -eq 0 ]] && echo "Results: all passed" || echo "Results: $FAILS failed"
[[ "$FAILS" -eq 0 ]]
