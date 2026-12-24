#!/bin/bash
# bench/predict.sh --expect TEXT [--root DIR] [--records DIR] [PATH...]
# Records what a change to Helm's own prompts should fix, BEFORE any bench result is known (PRED-01).
# Order of use: edit the covered prompts, run this script, then run the bench. The record pins the
# hash of the edited files, so it can only be written once the edit exists; "before" means before the
# result is known, and a record is never rewritten, so a prediction cannot be fitted to a result.
#
# Writes <records>/<first 12 hex of promptHash>/record.json (records defaults to <root>/bench/predictions)
# and prints that path on stdout. Exit 0 written, 1 refused (empty statement, record already exists),
# 2 the covered set could not be hashed (see bench/lib/prompt-hash.sh). A refusal writes nothing.
# With one or more PATH, the same record is offered for prompts the user writes (advice only, D-04, D-11):
# kind "user", one part per path as given, records defaulting to .claude/predictions under the current
# directory (git-ignored, so the user's own prompts never land in a tracked folder). It never blocks:
# success exits 0. A PATH must be a readable file (else exit 1) and may not be one of Helm's covered files
# under DIR (exit 1): a Helm record must cover the whole set, so run the script with no path for those.
# Plan 3's outcome step appends to outcomes and regressions and places paired bench results beside it.
#
# record.json:
#   schema 1; kind "helm"; createdAt UTC YYYY-MM-DDTHH:MM:SSZ; expectedFix (statement, trimmed);
#   promptHash (64 hex); parts [{name, files, sha256}] as bench/lib/prompt-hash.sh prints them;
#   outcomes [] until the outcome step runs; each entry: recordedAt, model, tasks, baseFile,
#     changeFile (outcome-<N>-base.json / outcome-<N>-change.json beside the record, N counts 1),
#     base and change each {passed, total, costUsd}, scoreDeltaPp, costDeltaUsd;
#   regressions [] until a worse run is recorded; each entry: recordedAt, outcome (that N), model,
#     scoreDeltaPp, costDeltaUsd, scoreLower, costHigher.
# Bash 3.2.

set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$HERE/.." && pwd)" records="" expect="" PATHS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --expect) expect="${2-}"; shift $(( $# > 1 ? 2 : 1 )) ;;
    --root) root="${2-}"; shift $(( $# > 1 ? 2 : 1 )) ;;
    --records) records="${2-}"; shift $(( $# > 1 ? 2 : 1 )) ;;
    --*) echo "predict: unknown option: $1" >&2; exit 1 ;;
    *) PATHS="$PATHS$1"$'\n'; shift ;;
  esac
done
set --
while IFS= read -r p; do [ -n "$p" ] && set -- "$@" "$p"; done <<EOF
$PATHS
EOF

TRIM='gsub("^\\s+|\\s+$"; "")'
jq -en --arg e "$expect" "(\$e | $TRIM) != \"\"" >/dev/null || { echo "predict: --expect needs a non-empty statement of what the change should fix" >&2; exit 1; }

kind=helm
if [ $# -gt 0 ]; then
  kind=user
  for p in "$@"; do
    [ -f "$p" ] && [ -r "$p" ] || { echo "predict: not a readable file: $p" >&2; exit 1; }
    for c in "$root"/orchestration/prompts/task-drafting-mode.md "$root"/orchestration/prompts/dashboard-*.md "$root"/orchestration/prompts/worker-*.md "$root"/orchestration/lib/dispatch-task.sh "$root"/orchestration/lib/worker-rules.sh; do
      # -ef compares the files themselves, so a `..` spelling or a symlink cannot slip past
      [ "$p" -ef "$c" ] && { echo "predict: $p is one of Helm's covered prompt files; run this script with no path to record the whole covered set" >&2; exit 1; }
    done
  done
  records="${records:-$PWD/.claude/predictions}"
fi

ERR="$(mktemp)" || exit 2
trap 'rm -f "$ERR"' EXIT
if [ "$kind" = user ]; then
  hashout="$(bash "$HERE/lib/prompt-hash.sh" --files "$@" 2>"$ERR")" || { cat "$ERR" >&2; exit 2; }
else
  hashout="$(bash "$HERE/lib/prompt-hash.sh" --root "$root" 2>"$ERR")" || { cat "$ERR" >&2; exit 2; }
fi

hash="$(printf '%s' "$hashout" | jq -r .promptHash)"
dir="${records:-$root/bench/predictions}/${hash:0:12}"
rec="$dir/record.json"
[ ! -e "$rec" ] || { echo "predict: a prediction already exists for this prompt hash, not rewritten: $rec" >&2; exit 1; }

mkdir -p "$dir" || exit 2
tmp="$dir/.record.$$.tmp"
jq -n --arg kind "$kind" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg e "$expect" --argjson h "$hashout" \
  "{schema: 1, kind: \$kind, createdAt: \$at, expectedFix: (\$e | $TRIM), promptHash: \$h.promptHash, parts: \$h.parts, outcomes: [], regressions: []}" > "$tmp" || { rm -f "$tmp"; exit 2; }
# A hard link fails when the record exists, so two runs racing cannot overwrite each other, and a reader never sees half a file.
ln "$tmp" "$rec" 2>/dev/null; linked=$?
rm -f "$tmp"
[ $linked -eq 0 ] || { echo "predict: a prediction already exists for this prompt hash, not rewritten: $rec" >&2; exit 1; }
printf '%s\n' "$rec"
