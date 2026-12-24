#!/usr/bin/env bash
# bench/lib/pair.sh: each reason a pair is refused, the order-insensitive task set, and no score or cost threshold.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
ok() { if eval "$2"; then echo "PASS: $1"; pass=$((pass+1)); else echo "FAIL: $1"; fail=$((fail+1)); fi; }
# shellcheck source=/dev/null
. "$ROOT/test/fixtures/prediction-fixture.sh"

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
P="$ROOT/bench/lib/pair.sh"
HASH="$(printf 'a%.0s' $(seq 1 64))"
pf_make_result "$T/base.json" base haiku 10 14 1.5 ""
pf_make_result "$T/change.json" change haiku 12 14 1.4 "$HASH"
# mut FILE JQ-FILTER: a copy of FILE changed through jq; prints the copy's path.
mut() { local f; f="$(mktemp "$T/m.XXXXXX")" && jq -c "$2" "$1" > "$f" && printf '%s' "$f"; }
run() { out="$(bash "$P" "$@")"; rc=$?; }

run "$HASH" "$T/base.json" "$T/change.json"
ok "valid pair prints nothing, exit 0" '[[ $rc -eq 0 && -z "$out" ]]'

run "$HASH" "$T/change.json" "$T/base.json"
ok "swapped roles print both role problems, exit 1" '[[ $rc -eq 1 && "$out" == *"$T/change.json: not a base result"* && "$out" == *"$T/base.json: not a change result"* ]]'

run "$HASH" "$T/base.json" "$(mut "$T/change.json" '.modelAlias="sonnet"')"
ok "different modelAlias prints different model" '[[ $rc -eq 1 && "$out" == "different model" ]]'
run "$HASH" "$T/base.json" "$(mut "$T/change.json" '.models=["claude-haiku-other"]')"
ok "different models id prints different model" '[[ $rc -eq 1 && "$out" == "different model" ]]'

# models BASE-IDS CHANGE-IDS: runs an opus pair whose .models are these JSON arrays.
models() { run "$HASH" "$(mut "$T/base.json" ".modelAlias=\"opus\"|.models=$1")" "$(mut "$T/change.json" ".modelAlias=\"opus\"|.models=$2")"; }
models '["claude-opus-5-6"]' '["claude-haiku-5-5","claude-opus-5-6"]'
ok "haiku side call on one side prints nothing" '[[ $rc -eq 0 && -z "$out" ]]'
models '["claude-opus-5-5"]' '["claude-haiku-5-5","claude-opus-5-6"]'
ok "other main version with a haiku side call prints different model" '[[ $rc -eq 1 && "$out" == "different model" ]]'
models '["claude-haiku-5-5"]' '["claude-haiku-5-5","claude-opus-5-6"]'
ok "main model missing on one side prints different model" '[[ $rc -eq 1 && "$out" == "different model" ]]'
models '["claude-haiku-5-5"]' '["claude-sonnet-5-5"]'
ok "no main model on either side compares the full lists" '[[ $rc -eq 1 && "$out" == "different model" ]]'
models '[1]' '[2]'
ok "model ids that are not strings print unreadable result" '[[ $rc -eq 1 && "$out" == *"unreadable result"* ]]'

run "$HASH" "$T/base.json" "$(mut "$T/change.json" '.tasks|=.[1:]')"
ok "one task removed prints different task set" '[[ $rc -eq 1 && "$out" == "different task set" ]]'
run "$HASH" "$T/base.json" "$(mut "$T/change.json" '.tasks|=reverse')"
ok "same tasks in reverse order print nothing" '[[ $rc -eq 0 && -z "$out" ]]'

run "$HASH" "$T/base.json" "$(mut "$T/change.json" '.changeCoveredHash="b"')"
ok "other changeCoveredHash prints different prompt hash" '[[ $rc -eq 1 && "$out" == "different prompt hash" ]]'
run "$HASH" "$T/base.json" "$(mut "$T/change.json" 'del(.changeCoveredHash)')"
ok "missing changeCoveredHash prints different prompt hash" '[[ $rc -eq 1 && "$out" == "different prompt hash" ]]'
run "$HASH" "$T/base.json" "$(mut "$T/change.json" '.changePromptHash="x"')"
ok "changePromptHash is never read" '[[ $rc -eq 0 && -z "$out" ]]'

printf 'not json' > "$T/junk.json"
run "$HASH" "$T/base.json" "$T/junk.json"
ok "non-JSON file prints unreadable result naming it" '[[ $rc -eq 1 && "$out" == "$T/junk.json: unreadable result" ]]'
nt="$(mut "$T/base.json" 'del(.tasks)')"
run "$HASH" "$nt" "$T/change.json"
ok "file without tasks prints unreadable result naming it" '[[ $rc -eq 1 && "$out" == "$nt: unreadable result" ]]'

pf_make_result "$T/worse.json" change haiku 1 14 15 "$HASH"
run "$HASH" "$T/base.json" "$T/worse.json"
ok "far worse change run still passes: no threshold (D-09)" '[[ $rc -eq 0 && -z "$out" ]]'

run "$HASH" "$T/base.json"
ok "two arguments exit 2" '[[ $rc -eq 2 ]]'

echo "Results: $pass passed, $fail failed"; [[ $fail -eq 0 ]]
