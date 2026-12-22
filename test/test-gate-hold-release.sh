#!/bin/bash
# test/test-gate-hold-release.sh
# gate_hold_run's optional ninth argument: a function the wait loop calls about
# every 2 seconds; returning 0 ends the hold as `released`. A decision file wins
# over it, and with eight arguments the outcomes are unchanged. Each run is its own
# bash process (the loop installs traps in the caller's shell), in a disposable
# repository. Never touches the live .claude/gate-holds.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
LIB="$REPO_ROOT/orchestration/lib/gate-hold.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
check() { local name="$1"; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }

SCRATCH=$(mktemp -d) || { echo "FAIL: no scratch dir"; exit 1; }
SCRATCH=$(cd "$SCRATCH" && pwd -P)
trap 'cd / && rm -rf "$SCRATCH"' EXIT

FIX="$SCRATCH/repo"
mkdir -p "$FIX"
git -C "$FIX" init -q -b main
git -C "$FIX" config user.email test@example.com
git -C "$FIX" config user.name test
echo seed > "$FIX/seed.txt"; git -C "$FIX" add seed.txt; git -C "$FIX" commit -qm seed
"$REPO_ROOT/orchestration/init/init-state-store.sh" "$FIX" >/dev/null 2>&1
FIX=$(cd "$FIX" && pwd -P)
HOLD="$FIX/.claude/gate-holds"; mkdir -p "$HOLD"
HASH=$(printf 'x: op' | shasum -a 256 | awk '{print $1}')
ms() { perl -MTime::HiRes=time -e 'printf "%d", time*1000'; }

# run_hold id deadline [fn_name] -> background; outcome in $SCRATCH/<id>.out
# Defines never_fn (fails) and always_fn (succeeds) for the ninth argument.
run_hold() {
    local id="$1" dl="$2" fn="${3:-}"
    (
        cd "$FIX" || exit 1
        bash -c '
            source "$1"
            never_fn() { return 1; }
            always_fn() { return 0; }
            gate_hold_run "$2" "$3" lbl "$4" "$5" x op "$6" ${7:+"$7"}
            echo "rc=$? outcome=$GATE_HOLD_OUTCOME"
        ' _ "$LIB" "$HOLD" "$id" "$HASH" "$FIX" "$dl" "$fn" > "$SCRATCH/$id.out" 2>/dev/null
    ) &
    RH_PID=$!
}
wait_pending() { local n=50; while [ $n -gt 0 ] && [ ! -e "$HOLD/$1.pending" ]; do sleep 0.1; n=$((n-1)); done; [ -e "$HOLD/$1.pending" ]; }
decide() { printf '%s %s\n' "$2" "$HASH" > "$HOLD/.t.$1" && mv -f "$HOLD/.t.$1" "$HOLD/$1.decision"; }

# --- a function returning 0 releases the hold within 3 seconds ---
T0=$(ms); run_hold rel-1 30 always_fn
wait "$RH_PID"; EL=$(( $(ms) - T0 ))
check "release: outcome released, return 0" grep -q '^rc=0 outcome=released$' "$SCRATCH/rel-1.out"
check "release: within 3 s ($EL ms)" [ "$EL" -lt 3000 ]
check "release: the pending record is gone" [ ! -e "$HOLD/rel-1.pending" ]

# --- the function is not called more often than every 2 s ---
CALLS="$SCRATCH/calls"; : > "$CALLS"
(
    cd "$FIX" || exit 1
    export CALLS_F="$CALLS"
    bash -c '
        source "$1"
        cnt() { date +%s >> "$CALLS_F"; return 1; }
        gate_hold_run "$2" "$3" lbl "$4" "$5" x op 7 cnt
        echo "outcome=$GATE_HOLD_OUTCOME"
    ' _ "$LIB" "$HOLD" cnt-1 "$HASH" "$FIX" > "$SCRATCH/cnt-1.out" 2>/dev/null
)
N=$(grep -c . "$CALLS")
check "pace: 7 s deadline calls the function at most 3 times ($N), at least once" [ "$N" -ge 1 -a "$N" -le 3 ]
check "pace: a function that never releases ends in deadline" grep -q 'outcome=deadline' "$SCRATCH/cnt-1.out"

# --- a function that never returns 0 plus a deny decision ends in deny ---
run_hold den-1 30 never_fn
if wait_pending den-1; then
    decide den-1 deny; wait "$RH_PID"
    check "decision wins: never-releasing function + deny ends in deny" grep -q '^rc=0 outcome=deny$' "$SCRATCH/den-1.out"
else
    fail "decision wins: no pending record"; kill "$RH_PID" 2>/dev/null
fi

# --- a decision present when the function would release at once still wins ---
printf 'allow %s\n' "$HASH" > "$HOLD/win-1.decision"
run_hold win-1 30 always_fn; wait "$RH_PID"
check "decision wins: allow decision beats a function that returns 0" grep -q '^rc=0 outcome=allow$' "$SCRATCH/win-1.out"

# --- eight arguments: allow, deny and deadline as before ---
for V in allow deny; do
    run_hold old-$V 30
    if wait_pending old-$V; then
        decide old-$V $V; wait "$RH_PID"
        check "no ninth argument: $V" grep -q "^rc=0 outcome=$V\$" "$SCRATCH/old-$V.out"
    else
        fail "no ninth argument ($V): no pending record"; kill "$RH_PID" 2>/dev/null
    fi
done
run_hold old-dl 1; wait "$RH_PID"
check "no ninth argument: deadline" grep -q '^rc=0 outcome=deadline$' "$SCRATCH/old-dl.out"
check "no ninth argument: no pending record is left" [ -z "$(ls "$HOLD"/*.pending 2>/dev/null)" ]

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
