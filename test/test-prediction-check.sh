#!/usr/bin/env bash
# bench/lib/prediction-check.sh on stand-in trees (plain folders, no .git): AC1, AC3, the user-record boundary.
# The pair rule's own cases are test-prediction-pair.sh's.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
ok() { if eval "$2"; then echo "PASS: $1"; pass=$((pass+1)); else echo "FAIL: $1"; fail=$((fail+1)); fi; }
# shellcheck source=/dev/null
. "$ROOT/test/fixtures/prediction-fixture.sh"

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
CHK="$ROOT/bench/lib/prediction-check.sh"
PRED="$ROOT/bench/predict.sh"
ORCH=orchestration/prompts/task-drafting-mode.md
WORK=orchestration/prompts/worker-dependency-awareness.md
DISP=orchestration/lib/dispatch-task.sh
RULES=orchestration/lib/worker-rules.sh
run() { out="$(bash "$CHK" --root "$1" 2>&1)"; rc=$?; }
# edit TREE FILE FROM TO: reword FROM to TO in the stand-in file (sed to a new file, then rename).
edit() { sed "s|$3|$4|" "$1/$2" > "$1/new.tmp" && mv "$1/new.tmp" "$1/$2"; }
# mk_recorded DIR: tree with a Helm record, plus one valid pair beside it; prints nothing, sets REC to the record folder.
mk_recorded() {
    pf_make_root "$1"
    REC="$(dirname "$(bash "$PRED" --root "$1" --expect "stand-in fix")")"
    local h; h="$(jq -r .promptHash "$REC/record.json")"
    pf_make_result "$REC/outcome-1-base.json" base haiku 10 14 1.5 ""
    pf_make_result "$REC/outcome-1-change.json" change haiku 12 14 1.4 "$h"
    jq '.outcomes=[{baseFile:"outcome-1-base.json", changeFile:"outcome-1-change.json"}]' "$REC/record.json" > "$REC/r.tmp" && mv "$REC/r.tmp" "$REC/record.json"
}
# mk_stale DIR PART_EDIT_FN: recorded tree, one covered part edited, a second record made there that
# borrows the first record's pair (made at the old prompts).
mk_stale() {
    mk_recorded "$1"; local old="$REC"
    "$2" "$1"
    local new; new="$(dirname "$(bash "$PRED" --root "$1" --expect "second fix")")"
    cp "$old/outcome-1-base.json" "$old/outcome-1-change.json" "$new/"
    jq --argjson o "$(jq -c .outcomes "$old/record.json")" '.outcomes=$o' "$new/record.json" > "$new/r.tmp" && mv "$new/r.tmp" "$new/record.json"
}
edit_orch() { printf 'reworded orchestrator prompt\n' > "$1/$ORCH"; }
edit_disp_in() { edit "$1" "$DISP" 'dispatch text line one' 'dispatch text line ONE'; }
edit_rules_in() { edit "$1" "$RULES" 'rules text a' 'rules text A'; }

pf_make_root "$T/empty"
run "$T/empty"
ok "no records: exit 1, all four covered files named (AC1)" '[[ $rc -eq 1 && "$out" == *"$ORCH"* && "$out" == *"$WORK"* && "$out" == *"$DISP"* && "$out" == *"$RULES"* ]]'

mk_recorded "$T/a"; run "$T/a"
ok "recorded tree with a pair: exit 0, ok line (AC2)" '[[ $rc -eq 0 && "$out" == ok:* ]]'

edit_orch "$T/a"; run "$T/a"
ok "reworded orchestrator prompt: exit 1 naming it and none of the other three (AC1)" '[[ $rc -eq 1 && "$out" == *"$ORCH changed with no prediction record"* && "$out" != *"$WORK"* && "$out" != *"$DISP"* && "$out" != *"$RULES"* ]]'

mk_recorded "$T/b"; edit "$T/b" "$DISP" 'echo before' 'echo BEFORE'; run "$T/b"
ok "edit outside every marker pair: still exit 0 (D-07)" '[[ $rc -eq 0 ]]'

mk_recorded "$T/c"; jq '.outcomes=[]' "$REC/record.json" > "$REC/r.tmp" && mv "$REC/r.tmp" "$REC/record.json"; run "$T/c"
ok "outcomes emptied: exit 1, no paired bench result" '[[ $rc -eq 1 && "$out" == *"no paired bench result"* ]]'

mk_recorded "$T/d"; rm "$REC/outcome-1-change.json"; run "$T/d"
ok "change file deleted: exit 1, result file missing" '[[ $rc -eq 1 && "$out" == *"result file missing"* ]]'

# mutate_change TREE JQ: change the stand-in pair's change file through jq.
mutate_change() { jq -c "$2" "$REC/outcome-1-change.json" > "$REC/c.tmp" && mv "$REC/c.tmp" "$REC/outcome-1-change.json"; }
mk_recorded "$T/e1"; mutate_change "$T/e1" '.changeCoveredHash="b"'; run "$T/e1"
ok "change file other changeCoveredHash: exit 1, different prompt hash (AC3)" '[[ $rc -eq 1 && "$out" == *"different prompt hash"* ]]'
mk_recorded "$T/e2"; mutate_change "$T/e2" '.tasks|=.[1:]'; run "$T/e2"
ok "change file one task removed: exit 1, different task set (AC3)" '[[ $rc -eq 1 && "$out" == *"different task set"* ]]'
mk_recorded "$T/e3"; mutate_change "$T/e3" '.modelAlias="sonnet"'; run "$T/e3"
ok "change file other modelAlias: exit 1, different model (AC3)" '[[ $rc -eq 1 && "$out" == *"different model"* ]]'

mk_stale "$T/s1" edit_orch; run "$T/s1"
ok "stale pair after an orchestrator prompt edit: exit 1, different prompt hash" '[[ $rc -eq 1 && "$out" == *"different prompt hash"* ]]'
mk_stale "$T/s2" edit_disp_in; run "$T/s2"
ok "stale pair after an edit inside the dispatch region: exit 1, different prompt hash" '[[ $rc -eq 1 && "$out" == *"different prompt hash"* ]]'
mk_stale "$T/s3" edit_rules_in; run "$T/s3"
ok "stale pair after an edit inside the worker-rules region: exit 1, different prompt hash" '[[ $rc -eq 1 && "$out" == *"different prompt hash"* ]]'

mk_recorded "$T/u1"; jq '.kind="user"' "$REC/record.json" > "$REC/r.tmp" && mv "$REC/r.tmp" "$REC/record.json"; run "$T/u1"
ok "valid record turned into kind user: exit 1, it does not stand in" '[[ $rc -eq 1 ]]'

mk_recorded "$T/u2"; printf 'my own prompt\n' > "$T/mine.md"
bash "$PRED" --root "$T/u2" --records "$T/u2/bench/predictions" --expect "advice" "$T/mine.md" >/dev/null; urc=$?
run "$T/u2"
ok "Helm record plus an extra user record: exit 0" '[[ $urc -eq 0 && $(ls "$T/u2/bench/predictions" | wc -l) -eq 2 && $rc -eq 0 ]]'

pf_make_root "$T/m"; grep -v 'prompt-text' "$T/m/$DISP" > "$T/m/new.tmp" && mv "$T/m/new.tmp" "$T/m/$DISP"; run "$T/m"
ok "dispatch-task.sh without markers: exit 2" '[[ $rc -eq 2 ]]'

# The repository itself (default root): a covered prompt edited without a record and a paired result fails here (PRED-04).
real_out="$(bash "$CHK" 2>&1)"; real_rc=$?
ok "real tree: every covered prompt has a prediction record and a paired bench result" '[[ $real_rc -eq 0 ]]'
[[ $real_rc -eq 0 ]] || printf '%s\n' "$real_out" | grep '^FAIL' >&2

echo "Results: $pass passed, $fail failed"; [[ $fail -eq 0 ]]
