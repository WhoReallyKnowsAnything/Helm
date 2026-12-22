#!/usr/bin/env bash
# bench/outcome.sh on stand-in trees and canned results: AC4 (observed score and cost in the record),
# AC5 and AC6 (regression written and kept). The pair rule's own cases are test-prediction-pair.sh's.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
ok() { if eval "$2"; then echo "PASS: $1"; pass=$((pass+1)); else echo "FAIL: $1"; fail=$((fail+1)); fi; }
# shellcheck source=/dev/null
. "$ROOT/test/fixtures/prediction-fixture.sh"

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
OUT="$ROOT/bench/outcome.sh"
PRED="$ROOT/bench/predict.sh"
CHK="$ROOT/bench/lib/prediction-check.sh"
run() { out="$(bash "$OUT" "$@" 2>&1)"; rc=$?; }
# mk NAME: stand-in tree with a fresh record; sets TREE, REC (record folder), H (its promptHash).
mk() {
    TREE="$T/$1"; pf_make_root "$TREE"
    REC="$(dirname "$(bash "$PRED" --root "$TREE" --expect "stand-in fix")")"
    H="$(jq -r .promptHash "$REC/record.json")"
}
# pair NAME BASE_PASSED BASE_COST CHANGE_PASSED CHANGE_COST: two sonnet results (14 tests each) in $T; sets B and C.
pair() {
    B="$T/$1-base.json"; C="$T/$1-change.json"
    pf_make_result "$B" base sonnet "$2" 14 "$3" ""
    pf_make_result "$C" change sonnet "$4" 14 "$5" "$H"
}
# state: record bytes plus the folder's file list, to show a refusal changed nothing.
state() { (ls -A "$REC"; cat "$REC/record.json") | cksum; }

mk a; pair a 10 0.50 12 0.40
before="$(jq -c 'del(.outcomes)' "$REC/record.json")"
bash "$CHK" --root "$TREE" >/dev/null 2>&1; pre=$?
run --record "$REC/record.json" --base "$B" --change "$C"
ok "valid sonnet pair: exit 0, one outcome with model, tasks, both aggregates and both deltas (AC4)" \
  '[[ $rc -eq 0 ]] && jq -e ".outcomes|length==1 and (.[0]|.model==\"sonnet\" and .tasks==[\"docstring\",\"off-by-one\"] and .base=={passed:10,total:14,costUsd:0.5} and .change=={passed:12,total:14,costUsd:0.4} and .scoreDeltaPp==14.29 and .costDeltaUsd==-0.1 and .baseFile==\"outcome-1-base.json\" and .changeFile==\"outcome-1-change.json\")" "$REC/record.json" >/dev/null'
ok "the pair is copied beside the record, byte-identical" \
  'cmp -s "$B" "$REC/outcome-1-base.json" && cmp -s "$C" "$REC/outcome-1-change.json"'
ok "prediction fields and regressions are untouched" \
  '[[ "$(jq -c "del(.outcomes)" "$REC/record.json")" == "$before" && "$(jq -c .regressions "$REC/record.json")" == "[]" ]]'
ok "check script: exit 1 no paired bench result before the step, exit 0 after it" \
  '[[ $pre -eq 1 ]] && bash "$CHK" --root "$TREE" >/dev/null 2>&1'

first="$(jq -c '.outcomes[0]' "$REC/record.json")"
pair a2 8 0.30 9 0.30
run --record "$REC/record.json" --base "$B" --change "$C"
ok "second pair: outcome 2 is added, first entry and copies unchanged" \
  '[[ $rc -eq 0 && "$out" == "outcome 2 recorded"* && "$(jq -c ".outcomes[0]" "$REC/record.json")" == "$first" && "$(jq ".outcomes|length" "$REC/record.json")" == 2 ]] && [[ -f "$REC/outcome-2-base.json" && -f "$REC/outcome-2-change.json" ]] && cmp -s "$T/a-base.json" "$REC/outcome-1-base.json"'

# refuse NAME: the pair just built by pair() is refused with exit 1 and nothing changes.
refuse() {
    local s; s="$(state)"
    run --record "$REC/record.json" --base "$B" --change "$C"
    ok "$1: exit 1, record and folder unchanged" '[[ $rc -eq 1 && "$(state)" == "$s" ]]'
}
mk r1; pair r1 10 0.5 12 0.4; pf_make_result "$C" change haiku 12 14 0.4 "$H"; refuse "different model"
mk r2; pair r2 10 0.5 12 0.4; jq '.tasks|=.[1:]' "$C" > "$C.t" && mv "$C.t" "$C"; refuse "different task set"
mk r3; pair r3 10 0.5 12 0.4; pf_make_result "$C" change sonnet 12 14 0.4 "bbbb"; refuse "change file hash is not the record's promptHash"
mk r4; pair r4 10 0.5 12 0.4; echo 'not json' > "$C"; refuse "non-JSON change file"
mk r5; pair r5 10 0.5 12 0.4; jq 'del(.aggregate.costUsd)' "$C" > "$C.t" && mv "$C.t" "$C"; refuse "change file without aggregate.costUsd"
ok "a missing costUsd is named unreadable result" '[[ "$out" == *"unreadable result"* ]]'
mk r6; pair r6 10 0.5 12 0.4; : > "$REC/outcome-1-base.json"; refuse "outcome-1 file already beside the record"

# reg NAME BASE_PASSED BASE_COST CHANGE_PASSED CHANGE_COST: fresh record, pair recorded; leaves rc, out.
reg() { mk "$1"; pair "$1" "$2" "$3" "$4" "$5"; run --record "$REC/record.json" --base "$B" --change "$C"; }
regs() { jq -c ".regressions" "$REC/record.json"; }

reg g1 12 0.50 10 0.40
ok "lower score, lower cost: exit 0, one regression with scoreLower only and both deltas (AC5)" \
  '[[ $rc -eq 0 && "$out" == *"regression recorded"* ]] && jq -e "length==1 and (.[0]|.outcome==1 and .model==\"sonnet\" and .scoreLower==true and .costHigher==false and .scoreDeltaPp==-14.29 and .costDeltaUsd==-0.1)" <<<"$(regs)" >/dev/null'
reg g2 12 0.50 12 0.60
ok "equal score, higher cost (0.50 to 0.60): costHigher only, scoreDeltaPp 0, costDeltaUsd 0.1" \
  'jq -e "length==1 and (.[0]|.scoreLower==false and .costHigher==true and .scoreDeltaPp==0 and .costDeltaUsd==0.1)" <<<"$(regs)" >/dev/null'
reg g3 12 0.50 10 0.60
ok "lower score and higher cost: both flags true" \
  'jq -e "length==1 and (.[0]|.scoreLower and .costHigher)" <<<"$(regs)" >/dev/null'
reg g4 12 0.50 12 0.50
ok "equal score and equal cost: no regression, no regression line" '[[ "$(regs)" == "[]" && "$out" != *"regression recorded"* ]]'
reg g5 10 0.50 12 0.40
ok "better score and lower cost: no regression" '[[ "$(regs)" == "[]" ]]'

# AC6: a regression, then a passing pair in the same record.
reg g6 12 0.50 10 0.40
saved="$(regs)"; first="$(jq -c '.outcomes[0]' "$REC/record.json")"
pair g6b 10 0.50 12 0.40
run --record "$REC/record.json" --base "$B" --change "$C"
ok "later passing pair: exit 0, the regression is still there byte-equal, two outcomes (AC6)" \
  '[[ $rc -eq 0 && "$(regs)" == "$saved" && "$(jq ".outcomes|length" "$REC/record.json")" == 2 && "$(jq -c ".outcomes[0]" "$REC/record.json")" == "$first" ]]'
ok "the later pair is copied as outcome 2, the first pair stays" \
  '[[ -f "$REC/outcome-2-base.json" && -f "$REC/outcome-2-change.json" && -f "$REC/outcome-1-base.json" ]] && cmp -s "$T/g6-base.json" "$REC/outcome-1-base.json"'

run --base "$B" --change "$C"
ok "missing --record: exit 2" '[[ $rc -eq 2 ]]'

echo "Results: $pass passed, $fail failed"; [[ $fail -eq 0 ]]
