#!/bin/bash
# bench/lib/pair.sh PROMPT_HASH BASE.json CHANGE.json
# Decides D-09's valid pair for a prediction record whose promptHash is PROMPT_HASH, and nothing else:
# a base result and a change result on the same task set and model, the change run recording that hash
# (changeCoveredHash, the hash of the whole covered set). Same model: equal modelAlias and equal ids holding
# that alias, so a side call to another model does not count; no such id: the full lists must match.
# No score, cost, commit or run-count check.
# stdout: one line per problem. Exit 0 valid pair (no output), 1 any problem, 2 wrong argument count.
[ $# -eq 3 ] || { echo "usage: pair.sh PROMPT_HASH BASE.json CHANGE.json" >&2; exit 2; }
hash="$1"; base="$2"; change="$3"
bad=0
say() { echo "$1"; bad=1; }
# readable FILE: parses, and has the string/array fields this rule reads (changeCoveredHash is judged apart).
readable() {
  jq -e 'try ((.variant|type=="string") and (.modelAlias|type=="string") and (.models|type=="array") and all(.models[]; type=="string")
    and (.tasks|type=="array") and all(.tasks[]; (.task|type=="string"))) catch false' "$1" >/dev/null 2>&1
}
ok_b=1; ok_c=1
readable "$base" || { say "$base: unreadable result"; ok_b=0; }
readable "$change" || { say "$change: unreadable result"; ok_c=0; }
[ $ok_b -eq 0 ] || [ "$(jq -r .variant "$base")" = base ] || say "$base: not a base result"
[ $ok_c -eq 0 ] || [ "$(jq -r .variant "$change")" = change ] || say "$change: not a change result"
if [ $ok_b -eq 1 ] && [ $ok_c -eq 1 ]; then
  model='.modelAlias as $a | (.models|sort) as $all | [$a, ($all|map(select(contains($a)))|if length > 0 then . else $all end)]'
  [ "$(jq -c "$model" "$base")" = "$(jq -c "$model" "$change")" ] || say "different model"
  tasks='[.tasks[].task]|unique'
  [ "$(jq -c "$tasks" "$base")" = "$(jq -c "$tasks" "$change")" ] || say "different task set"
fi
[ $ok_c -eq 0 ] || [ "$(jq -r '.changeCoveredHash // empty' "$change")" = "$hash" ] || say "different prompt hash"
exit $bad
