#!/bin/bash
# test/test-session-cap.sh
# orchestration/lib/session-cap.sh: the amount rule, the per-worker and project
# cap setters and getters, and the two caller checks (worker ancestor, Helm app
# ancestor) answered under the real ancestry fixture test/fixtures/run-as-decider.sh.
# Fixture: a disposable git repo with a state store. Plain bash, no framework.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
LIB="$REPO_ROOT/orchestration/lib/session-cap.sh"
AS="$SCRIPT_DIR/fixtures/run-as-decider.sh"

FAILS=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }

SCRATCH="$(mktemp -d /tmp/scap.XXXXXX)" || exit 1
trap 'cd /; rm -rf "$SCRATCH"' EXIT

FIX="$SCRATCH/repo"
mkdir -p "$FIX"
git -C "$FIX" init -q -b main
git -C "$FIX" config user.email test@example.com
git -C "$FIX" config user.name test
echo seed > "$FIX/seed.txt"
git -C "$FIX" add seed.txt
git -C "$FIX" commit -qm seed
"$REPO_ROOT/orchestration/init/init-state-store.sh" "$FIX" >/dev/null 2>&1
FIX="$(cd "$FIX" && pwd -P)"
DB="$FIX/.claude/session-state.db"
sqlite3 "$DB" "INSERT INTO sessions (agent_id, worktree_path, status, model, effort, task_title) VALUES ('w1', '/tmp/w1', 'running', 'sonnet', 'high', 'a task'), ('w2', '/tmp/w2', 'blocked', 'opus', 'low', 'o''neil');"
row() { sqlite3 "$DB" "SELECT agent_id, worktree_path, status, model, effort, task_title, updated_at FROM sessions ORDER BY agent_id;"; }

# lib <function and arguments...>: run in a fresh shell against the fixture
lib() { ( export ORCH_PROJECT_ROOT="$FIX"; source "$LIB" && "$@" ); }

# 1. the amount rule
bad=""
for a in 0 0.00 -1 1e3 1.234 abc "" 5. .5 "1 2" 1,5 "5;DROP"; do
    lib session_cap_valid "$a" 2>/dev/null && bad="$bad [$a]"
done
good=""
for a in 5 5.0 5.00 0.01 20.5 1000000; do
    lib session_cap_valid "$a" || good="$good [$a]"
done
if [[ -z "$bad" && -z "$good" ]]; then
    pass "session_cap_valid accepts positive plain amounts and refuses the rest"
else
    fail "session_cap_valid accepted:${bad:- none} refused:${good:- none}"
fi

# 2. worker cap round trip changes only the cap; a second set replaces the first
BEFORE="$(row)"
lib session_cap_set_worker w1 12.5 2>/dev/null; RC1=$?
GOT1="$(lib session_cap_get_worker w1)"
lib session_cap_set_worker w1 3 2>/dev/null; RC2=$?
GOT2="$(lib session_cap_get_worker w1)"
if [[ "$RC1" -eq 0 && "$RC2" -eq 0 && "$GOT1" == 12.5 && "$GOT2" == 3.0 && "$(row)" == "$BEFORE" ]]; then
    pass "worker cap round trip, second set replaces the first, no other column changes"
else
    fail "worker cap rc=$RC1/$RC2 got='$GOT1'/'$GOT2' row changed=$([[ "$(row)" == "$BEFORE" ]] && echo no || echo yes)"
fi
[[ -z "$(lib session_cap_get_worker w2)" ]] && pass "an unset worker cap reads empty" || fail "unset worker cap not empty"

# 3. refusals: bad amount, unknown or malformed label, unreadable database
lib session_cap_set_worker w1 0 2>/dev/null; R_AMT=$?
lib session_cap_set_worker nobody 5 2>/dev/null; R_UNK=$?
lib session_cap_set_worker '../x' 5 2>/dev/null; R_LBL=$?
( export ORCH_PROJECT_ROOT="$SCRATCH"; source "$LIB" && session_cap_set_worker w1 5 ) 2>/dev/null; R_DB=$?
lib session_cap_set_project 1e3 2>/dev/null; R_PAMT=$?
if [[ "$R_AMT" -ne 0 && "$R_UNK" -ne 0 && "$R_LBL" -ne 0 && "$R_DB" -ne 0 && "$R_PAMT" -ne 0 \
      && "$(lib session_cap_get_worker w1)" == 3.0 && ! -e "$SCRATCH/.claude" ]]; then
    pass "setters refuse bad amount, unknown label, bad label and no database, leaving the cap alone"
else
    fail "refusal codes amt=$R_AMT unknown=$R_UNK label=$R_LBL db=$R_DB projamt=$R_PAMT"
fi
MSG="$(lib session_cap_set_worker nobody 5 2>&1)"
grep -q 'no session row for nobody' <<<"$MSG" && pass "unknown label names the missing row on stderr" || fail "unknown label message: $MSG"

# 4. project cap: none reads empty, set, second set replaces, still one row
EMPTY="$(lib session_cap_get_project)"
lib session_cap_set_project 20; P1=$?
lib session_cap_set_project 7.25; P2=$?
if [[ -z "$EMPTY" && "$P1" -eq 0 && "$P2" -eq 0 && "$(lib session_cap_get_project)" == 7.25 \
      && "$(sqlite3 "$DB" "SELECT count(*) FROM project_cap;")" -eq 1 ]]; then
    pass "project cap reads empty, then set, then replaced, in one row"
else
    fail "project cap empty='$EMPTY' rc=$P1/$P2 got='$(lib session_cap_get_project)'"
fi

# 5. caller checks under the real ancestry fixture
for kind in worker band app appclaude none; do
    case "$kind" in worker) WANT_W=yes; WANT_A=no ;; app) WANT_W=no; WANT_A=yes ;; *) WANT_W=no; WANT_A=no ;; esac
    GOT_W="$(env -u CLAUDECODE "$AS" "$kind" bash -c "source '$LIB'; session_cap_caller_is_worker && echo yes || echo no")"
    GOT_A="$(env -u CLAUDECODE "$AS" "$kind" bash -c "source '$LIB'; session_cap_caller_is_app && echo yes || echo no")"
    if [[ "$GOT_W" == "$WANT_W" && "$GOT_A" == "$WANT_A" ]]; then
        pass "caller checks under $kind: worker=$GOT_W app=$GOT_A"
    else
        fail "caller checks under $kind: worker=$GOT_W (want $WANT_W) app=$GOT_A (want $WANT_A)"
    fi
done

# 6. script mode: only the app sets a cap, every other caller is refused with
#    one Error line, exit 1 and the stored cap unchanged (AC5)
run_script() { # kind args...: the script as a child of the fixture, clean of Claude markers
    local kind="$1"; shift
    ORCH_PROJECT_ROOT="$FIX" env -u CLAUDECODE -u CLAUDE_CODE_SESSION_ID "$AS" "$kind" bash "$LIB" "$@"
}
lib session_cap_set_worker w1 3 2>/dev/null
lib session_cap_set_project 7.25

run_script app worker w1 9.5 >"$SCRATCH/out" 2>"$SCRATCH/err"; RC=$?
if [[ "$RC" -eq 0 && "$(lib session_cap_get_worker w1)" == 9.5 && ! -s "$SCRATCH/out" && ! -s "$SCRATCH/err" ]]; then
    pass "script mode as the app sets a worker cap, exit 0, silent"
else
    fail "script mode app worker rc=$RC cap=$(lib session_cap_get_worker w1) out/err not empty=$([[ -s "$SCRATCH/out" || -s "$SCRATCH/err" ]] && echo yes || echo no)"
fi
run_script app project 40 >/dev/null 2>&1; RC=$?
[[ "$RC" -eq 0 && "$(lib session_cap_get_project)" == 40.0 ]] && pass "script mode as the app sets the project cap" || fail "script mode app project rc=$RC"

lib session_cap_set_worker w1 3 2>/dev/null
lib session_cap_set_project 7.25
for kind in worker band appclaude none; do
    run_script "$kind" worker w1 99 >/dev/null 2>"$SCRATCH/err"; R1=$?
    run_script "$kind" project 99 >/dev/null 2>&1; R2=$?
    if [[ "$R1" -eq 1 && "$R2" -eq 1 && "$(wc -l <"$SCRATCH/err" | tr -d ' ')" -eq 1 ]] && grep -q '^Error: session-cap refused: ' "$SCRATCH/err" \
       && [[ "$(lib session_cap_get_worker w1)/$(lib session_cap_get_project)" == "3.0/7.25" ]]; then
        pass "script mode refuses a $kind caller, one Error line, cap unchanged"
    else
        fail "script mode $kind caller rc=$R1/$R2 caps=$(lib session_cap_get_worker w1)/$(lib session_cap_get_project)"
    fi
done

# the marker variable alone refuses even under the app
ORCH_PROJECT_ROOT="$FIX" CLAUDECODE=1 "$AS" app bash "$LIB" worker w1 99 >/dev/null 2>&1; RC=$?
[[ "$RC" -eq 1 && "$(lib session_cap_get_worker w1)" == 3.0 ]] && pass "script mode refuses the Claude Code marker alone, cap unchanged" || fail "script mode marker rc=$RC"

# 7. clear: only the app removes the project cap, through the same caller checks
for kind in worker band appclaude none; do
    run_script "$kind" clear project >/dev/null 2>"$SCRATCH/err"; RC=$?
    if [[ "$RC" -eq 1 && "$(lib session_cap_get_project)" == 7.25 ]] && grep -q '^Error: session-cap refused: ' "$SCRATCH/err"; then
        pass "script mode refuses a $kind caller's clear, cap unchanged"
    else
        fail "script mode $kind clear rc=$RC cap=$(lib session_cap_get_project)"
    fi
done
for marker in CLAUDECODE CLAUDE_CODE_SESSION_ID; do
    ORCH_PROJECT_ROOT="$FIX" env -u CLAUDECODE -u CLAUDE_CODE_SESSION_ID "$marker=1" "$AS" app bash "$LIB" clear project >/dev/null 2>&1; RC=$?
    [[ "$RC" -eq 1 && "$(lib session_cap_get_project)" == 7.25 ]] && pass "script mode refuses clear with $marker set" || fail "script mode clear $marker rc=$RC"
done
run_script app clear project >"$SCRATCH/out" 2>"$SCRATCH/err"; RC=$?
if [[ "$RC" -eq 0 && "$(sqlite3 "$DB" "SELECT count(*) FROM project_cap;")" -eq 0 && ! -s "$SCRATCH/out" && ! -s "$SCRATCH/err" \
      && "$(lib session_cap_get_worker w1)" == 3.0 ]]; then
    pass "script mode as the app clears the project cap: no row, worker cap kept"
else
    fail "script mode app clear rc=$RC rows=$(sqlite3 "$DB" "SELECT count(*) FROM project_cap;")"
fi
run_script app clear project >/dev/null 2>&1; RC=$?
[[ "$RC" -eq 0 ]] && pass "clearing with no cap set succeeds" || fail "second clear rc=$RC"
lib session_cap_set_project 7.25
for args in "clear" "clear worker" "clear project extra"; do
    # shellcheck disable=SC2086
    run_script app $args >/dev/null 2>&1; [[ $? -eq 2 && "$(lib session_cap_get_project)" == 7.25 ]] || fail "bad clear usage [$args]"
done

# bad usage exits 2 and writes nothing
U=""
for args in "" "worker w1" "project" "worker w1 5 extra" "frobnicate 5"; do
    # shellcheck disable=SC2086
    run_script app $args >/dev/null 2>&1; [[ $? -eq 2 ]] || U="$U [$args]"
done
[[ -z "$U" && "$(lib session_cap_get_worker w1)/$(lib session_cap_get_project)" == "3.0/7.25" ]] \
    && pass "script mode bad usage exits 2 and writes nothing" || fail "script mode bad usage not 2:${U:- none}"

echo ""
[[ "$FAILS" -eq 0 ]] && echo "Results: all passed" || echo "Results: $FAILS failed"
[[ "$FAILS" -eq 0 ]]
