#!/bin/bash
# bench/outcome.sh --record PATH --base FILE --change FILE
# Adds the observed score and cost of one paired bench run to the prediction record PATH that
# bench/predict.sh wrote (PRED-02, D-12), and decides nothing but whether the pair is valid.
# FILE are bench results files (bench/run.sh). The pair must satisfy bench/lib/pair.sh against the
# record's promptHash (D-09: same tasks and model, the change run recording that hash). An invalid
# pair, or a file without aggregate passed / total (at least 1) / costUsd numbers, prints its
# problem lines on stderr, exits 1 and changes nothing: no copy, no record write.
# A valid pair is copied beside the record as outcome-<N>-base.json and outcome-<N>-change.json
# (N = number of existing outcomes + 1, so an earlier pair is never overwritten) and one entry is
# appended to the record's outcomes (format: header of bench/predict.sh). The new record is written
# through a temp file and renamed after the copies are in place. Nothing else in the record is
# edited, so a prediction cannot be altered once its result is known.
# Regression (PRED-03, D-10): when the change run scores lower (exact integer cross-multiplication, no
# rounding) or costs more than the base run (no noise margin), the same write appends one regressions
# entry holding both deltas and the two flags. It still exits 0 and blocks nothing; regressions are
# append-only and no later outcome touches them.
# Exit 0 recorded, 1 refused, 2 bad usage or an unusable record. Bash 3.2.

set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
record="" base="" change=""
while [ $# -gt 0 ]; do
  case "$1" in
    --record) record="${2-}"; shift $(( $# > 1 ? 2 : 1 )) ;;
    --base) base="${2-}"; shift $(( $# > 1 ? 2 : 1 )) ;;
    --change) change="${2-}"; shift $(( $# > 1 ? 2 : 1 )) ;;
    *) echo "outcome: unknown option: $1" >&2; exit 2 ;;
  esac
done
[ -n "$record" ] && [ -n "$base" ] && [ -n "$change" ] || { echo "usage: outcome.sh --record PATH --base FILE --change FILE" >&2; exit 2; }
[ -f "$record" ] || { echo "outcome: not a record file: $record" >&2; exit 2; }
jq -e 'type=="object" and .schema==1 and (.promptHash|type=="string") and (.outcomes|type=="array") and (.regressions|type=="array")' "$record" >/dev/null 2>&1 \
  || { echo "outcome: not a schema 1 prediction record: $record" >&2; exit 2; }

problems="$(bash "$HERE/lib/pair.sh" "$(jq -r .promptHash "$record")" "$base" "$change")" || { printf '%s\n' "$problems" >&2; exit 1; }

AGG='try (.aggregate | (.passed|type=="number") and (.total|type=="number") and .total>=1 and (.costUsd|type=="number")) catch false'
bad=0
for f in "$base" "$change"; do
  jq -e "$AGG" "$f" >/dev/null 2>&1 || { echo "$f: unreadable result" >&2; bad=1; }
done
[ $bad -eq 0 ] || exit 1

dir="$(dirname "$record")"
n=$(( $(jq '.outcomes|length' "$record") + 1 ))
bf="outcome-$n-base.json" cf="outcome-$n-change.json"
[ ! -e "$dir/$bf" ] && [ ! -e "$dir/$cf" ] || { echo "outcome: $bf or $cf already exists beside the record, not overwritten" >&2; exit 1; }

tmp="$dir/.record.$$.tmp"
cleanup() { rm -f "$dir/$bf" "$dir/$cf" "$tmp"; }
cp "$base" "$dir/$bf" && cp "$change" "$dir/$cf" || { cleanup; echo "outcome: could not copy the result files beside the record" >&2; exit 1; }

jq --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --argjson n "$n" --arg bf "$bf" --arg cf "$cf" \
  --slurpfile b "$base" --slurpfile c "$change" '
  def r(d): (. * pow(10; d) | round) / pow(10; d);
  ($b[0].aggregate | {passed, total, costUsd}) as $bs
  | ($c[0].aggregate | {passed, total, costUsd}) as $cs
  | (($cs.passed / $cs.total - $bs.passed / $bs.total) * 100 | r(2)) as $sd
  | (($cs.costUsd - $bs.costUsd) | r(4)) as $cd
  | ($cs.passed * $bs.total < $bs.passed * $cs.total) as $lower
  | ($cs.costUsd > $bs.costUsd) as $higher
  | .outcomes += [{recordedAt: $at, model: $b[0].modelAlias, tasks: ([$b[0].tasks[].task] | unique),
      baseFile: $bf, changeFile: $cf, base: $bs, change: $cs, scoreDeltaPp: $sd, costDeltaUsd: $cd}]
  | if $lower or $higher then .regressions += [{recordedAt: $at, outcome: $n, model: $b[0].modelAlias,
      scoreDeltaPp: $sd, costDeltaUsd: $cd, scoreLower: $lower, costHigher: $higher}] else . end' \
  "$record" > "$tmp" && mv "$tmp" "$record" || { cleanup; echo "outcome: could not write the record" >&2; exit 1; }

jq -r --argjson n "$n" '.outcomes[-1] | "outcome \($n) recorded: model \(.model), scoreDeltaPp \(.scoreDeltaPp), costDeltaUsd \(.costDeltaUsd)"' "$record"
jq -r --argjson n "$n" '.regressions[-1] | select(.outcome == $n) | "regression recorded (scoreLower \(.scoreLower), costHigher \(.costHigher)); nothing is blocked, you decide"' "$record"
