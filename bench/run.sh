#!/bin/bash
# bench/run.sh --models LIST --base TREE --change TREE [--tasks IDS] [--reps N]
#              [--only base|change] [--deadline SECS] [--results DIR] [--scratch DIR]
# Runs the fixed task set under two Helm trees (base = without the change,
# change = with it) for each named model, and writes one results file per pass.
#
# LIVE SPEND: every worker is a real Claude Code session. The script prints how
# many workers it will launch, and launches NOTHING unless BENCH_LIVE=1 is set.
#
# --models   comma list of opus, sonnet, ergo (no default)
# --base, --change   a Helm checkout or worktree each (the same folder may be given twice)
# --tasks    comma list of ids from bench/tasks.txt (default: all)
# --reps     runs per cell (default 1; small gaps are inside the noise)
# --deadline seconds per cell (default 900)
# --results  default bench/results;  --scratch  default ${TMPDIR:-/tmp}/helm-bench
# Bash 3.2.

set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

models="" base="" change="" tasks="" reps=1 only="" deadline=900
results="$HERE/results" scratch="${TMPDIR:-/tmp}/helm-bench"
while [ $# -gt 0 ]; do
  case "$1" in
    --models) models="${2-}"; shift 2 ;;
    --base) base="${2-}"; shift 2 ;;
    --change) change="${2-}"; shift 2 ;;
    --tasks) tasks="${2-}"; shift 2 ;;
    --reps) reps="${2-}"; shift 2 ;;
    --only) only="${2-}"; shift 2 ;;
    --deadline) deadline="${2-}"; shift 2 ;;
    --results) results="${2-}"; shift 2 ;;
    --scratch) scratch="${2-}"; shift 2 ;;
    *) echo "bench: unknown argument: $1" >&2; exit 2 ;;
  esac
done
die() { echo "bench: $1" >&2; exit 2; }

for tool in git jq node tmux sqlite3; do
  command -v "$tool" >/dev/null 2>&1 || die "$tool not found"
done

[ -n "$models" ] || die "--models is required (comma list of opus, sonnet, ergo)"
IFS=, read -r -a model_list <<< "$models"
for m in "${model_list[@]}"; do
  case "$m" in opus|sonnet|ergo) ;; *) die "unknown model '$m' (opus, sonnet or ergo)" ;; esac
done

check_tree() {
  [ -n "$2" ] || die "$1 is required (a Helm checkout or worktree)"
  [ "$(git -C "$2" rev-parse --is-inside-work-tree 2>/dev/null)" = true ] || die "$1: not a git work tree: $2"
  [ -f "$2/orchestration/lib/dispatch-task.sh" ] || die "$1: no orchestration/lib/dispatch-task.sh in $2"
}
check_tree --base "$base"
check_tree --change "$change"

if [ -n "$tasks" ]; then
  IFS=, read -r -a task_list <<< "$tasks"
else
  task_list=()
  while IFS= read -r id; do [ -n "$id" ] && task_list[${#task_list[@]}]="$id"; done < "$HERE/tasks.txt"
fi
for t in "${task_list[@]}"; do
  grep -qxF -- "$t" "$HERE/tasks.txt" || die "unknown task id '$t'"
done

case "$reps$deadline" in ''|*[!0-9]*) die "--reps and --deadline must be whole numbers" ;; esac
[ "$reps" -ge 1 ] && [ "$deadline" -ge 1 ] || die "--reps and --deadline must be at least 1"
case "$only" in ''|base|change) ;; *) die "--only takes base or change" ;; esac

variants=2
[ -n "$only" ] && variants=1
variant_list="base change"
[ -n "$only" ] && variant_list="$only"

# Ergo is set up when the tree's OWN check passes (D-19); a tree without
# orchestration/lib/ergo-route.sh counts as not set up. The bench names no Ergo
# file of its own and never starts or stops the proxy.
ergo_ready() {
  ( [ -f "$1/orchestration/lib/ergo-route.sh" ] && source "$1/orchestration/lib/ergo-route.sh" && ergo_dispatch_check ergo ) >/dev/null 2>&1
}

# The passes that will run, as model:variant; the count below is of these.
passes=() skipped=""
for model in "${model_list[@]}"; do
  for variant in $variant_list; do
    if [ "$model" = ergo ]; then
      if [ "$variant" = base ]; then ergo_tree="$base"; else ergo_tree="$change"; fi
      if ! ergo_ready "$ergo_tree"; then skipped=", less the Ergo passes: not set up"; continue; fi
    fi
    passes[${#passes[@]}]="$model:$variant"
  done
done
workers=$(( ${#task_list[@]} * reps * ${#passes[@]} ))
echo "bench: $workers workers will launch (${#task_list[@]} tasks x $reps reps x $variants variants x ${#model_list[@]} models)$skipped"

if [ "${BENCH_LIVE:-}" != 1 ]; then
  echo "set BENCH_LIVE=1 to launch them: real Claude Code workers spend real money"
  exit 2
fi

tree_sha() { git -C "$1" rev-parse HEAD; }
# sha256 of the worker prompt files the launch command reads, concatenated in
# C-locale name order (the orchestrator prompt is not read by a worker, so it
# is not part of what a pass can A/B, D-08)
prompt_hash() { ( LC_ALL=C; cat "$1"/orchestration/prompts/worker-*.md ) | shasum -a 256 | cut -d' ' -f1; }

base_sha="$(tree_sha "$base")" || exit 1
change_sha="$(tree_sha "$change")" || exit 1
base_hash="$(prompt_hash "$base")"
change_hash="$(prompt_hash "$change")"
# Hash of the whole covered prompt set of the change tree (bench/lib/prompt-hash.sh, the one a
# prediction record pins, D-09). A tree it refuses stops the run here, before any cell launches.
covered_json="$(bash "$HERE/lib/prompt-hash.sh" --root "$change")" || exit 2
change_covered_hash="$(printf '%s' "$covered_json" | jq -r .promptHash)"
key="$(printf '%.12s-%.12s-%.12s' "$base_sha" "$change_sha" "$change_hash")"

# One pass = one model under one variant's tree, over every task and rep.
# Results file: <results>/<key>/<model>-<variant>.json, written atomically, with
# derived numbers only (D-10); compare and the results check read this shape:
#   schema 1, variant (base|change), modelAlias (opus|sonnet|ergo), reps,
#   baseSha, changeSha, basePromptHash, changePromptHash (worker prompt files only),
#   changeCoveredHash (promptHash of the whole covered set in the change tree, from
#   bench/lib/prompt-hash.sh, what a prediction record pins; same value in both passes),
#   claudeVersion and rulesFingerprint (the cells' common value, "mixed" if they differ),
#   models (sorted exact ids), tasks (cell records, run order), aggregate
#   {passed,total,costUsd,tokens,turns,wallSecs} summed over the cells.
# Cell record: task, rep, passed, total, costUsd, costComputable, tokens, turns,
#   wallSecs, endedBy (done|timed-out), models, claudeVersion, rulesFingerprint.
# A cell that fails ends the run (exit 1) and its pass writes no file.
run_pass() {
  local model="$1" variant="$2" tree dir cells t r rec out tmpfile
  if [ "$variant" = base ]; then tree="$base"; else tree="$change"; fi
  dir="$scratch/$key/$model-$variant"
  mkdir -p "$dir" || return 1
  cells="$dir/cells.jsonl"
  : > "$cells"
  for t in "${task_list[@]}"; do
    r=1
    while [ "$r" -le "$reps" ]; do
      echo "bench: $model $variant $t rep $r" >&2
      rec="$(bash "$HERE/lib/cell.sh" --tree "$tree" --task "$HERE/tasks/$t" --model "$model" \
        --deadline "$deadline" --rep "$r" --scratch "$dir")" \
        || { echo "bench: cell failed ($model $variant $t rep $r); no results file for this pass" >&2; return 1; }
      printf '%s\n' "$rec" >> "$cells"
      r=$((r + 1))
    done
  done
  mkdir -p "$results/$key" || return 1
  out="$results/$key/$model-$variant.json"
  tmpfile="$(mktemp "$results/$key/.tmp.XXXXXX")" || return 1
  jq -s --arg variant "$variant" --arg model "$model" --argjson reps "$reps" \
    --arg bs "$base_sha" --arg cs "$change_sha" --arg bh "$base_hash" --arg ch "$change_hash" --arg cch "$change_covered_hash" '
    def common: unique | if length == 1 then .[0] else "mixed" end;
    def sum(f): map(f) | add;
    {schema: 1, variant: $variant, modelAlias: $model, reps: $reps,
     baseSha: $bs, changeSha: $cs, basePromptHash: $bh, changePromptHash: $ch, changeCoveredHash: $cch,
     claudeVersion: (map(.claudeVersion) | common),
     rulesFingerprint: (map(.rulesFingerprint) | common),
     models: (map(.models[]) | unique),
     tasks: .,
     aggregate: {passed: sum(.passed), total: sum(.total),
                 costUsd: ((sum(.costUsd) * 1e9 | round) / 1e9),
                 tokens: sum(.tokens), turns: sum(.turns), wallSecs: sum(.wallSecs)}}' "$cells" > "$tmpfile" \
    && mv "$tmpfile" "$out" || { rm -f "$tmpfile"; return 1; }
  echo "bench: wrote $out"
}

[ -z "$skipped" ] || echo "ergo not set up, skipped"
for pass in ${passes[@]+"${passes[@]}"}; do
  run_pass "${pass%:*}" "${pass#*:}" || exit 1
done
exit 0
