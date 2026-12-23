#!/bin/bash
# bench/lib/cell.sh --tree TREE --task TASK_DIR --model ALIAS --deadline SECS --scratch DIR [--rep N]
# Runs ONE cell (a task, a Helm tree and a model) and prints exactly one JSON
# object, the cell record, on stdout; progress and errors go to stderr. Exit 0
# whenever it produced a record, 1 when the worker could not be launched (or a
# step the record needs failed). No `set -e`: a failing step must still reach the
# cleanup. Bash 3.2.
#
# The worker is launched the one way Helm launches one (D-07): TREE's own
# orchestration/lib/dispatch-task.sh, run with ORCH_PROJECT_ROOT on a throwaway
# fixture project and ORCH_TMUX_SOCKET on a private tmux server that only this
# script ever starts and kills. The bench never answers a hold (D-18): the hold
# deadline is shortened in the server's environment, so a held call is denied.
# The cell ends when the worker's state row reads `done` and its result event is in,
# when the worker is idle after a result, or at the deadline (D-11); the out log is copied and the worktree scored BEFORE anything is killed.

set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

tree="" task="" model="" deadline="" scratch="" rep=1
while [ $# -gt 0 ]; do
  case "$1" in
    --tree) tree="${2-}"; shift 2 ;;
    --task) task="${2-}"; shift 2 ;;
    --model) model="${2-}"; shift 2 ;;
    --deadline) deadline="${2-}"; shift 2 ;;
    --scratch) scratch="${2-}"; shift 2 ;;
    --rep) rep="${2-}"; shift 2 ;;
    *) echo "cell.sh: unknown argument: $1" >&2; exit 2 ;;
  esac
done
case "$deadline$rep" in ''|*[!0-9]*) echo "cell.sh: --deadline and --rep must be whole numbers" >&2; exit 2 ;; esac
if [ -z "$tree" ] || [ -z "$task" ] || [ -z "$model" ] || [ -z "$deadline" ] || [ -z "$scratch" ]; then
  echo "usage: cell.sh --tree TREE --task TASK_DIR --model ALIAS --deadline SECS --scratch DIR [--rep N]" >&2
  exit 2
fi
tree="$(cd "$tree" 2>/dev/null && pwd -P)" || { echo "cell.sh: no such tree" >&2; exit 2; }
task="$(cd "$task" 2>/dev/null && pwd -P)" || { echo "cell.sh: no such task folder" >&2; exit 2; }
mkdir -p "$scratch" && scratch="$(cd "$scratch" && pwd -P)" || exit 2
task_id="$(basename "$task")"
label="bench-$task_id"
dispatch="$tree/orchestration/lib/dispatch-task.sh"
[ -f "$dispatch" ] || { echo "cell.sh: $dispatch not found" >&2; exit 2; }

tmp="" proj="" sock="" sockpath=""
# Idempotent: runs from the normal path, and from the EXIT trap on any exit or signal.
cleanup() {
  if [ -n "$proj" ] && [ -n "$sock" ]; then
    ORCH_PROJECT_ROOT="$proj" bash "$dispatch" --kill "$label" >/dev/null 2>&1
  fi
  [ -n "$sock" ] && command tmux -L "$sock" kill-server 2>/dev/null
  # tmux leaves the (dead) socket file behind after kill-server
  case "$sockpath" in */"$sock") rm -f "$sockpath" ;; esac
  [ -n "$tmp" ] && rm -rf "$tmp"
  tmp="" proj="" sock="" sockpath=""
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# (1) the throwaway project; always named bench-project (the generated worker
# rules carry the orchestrator name, so a fixed name keeps their fingerprint equal)
# The folder name is fixed, not random: the worker's first message carries its working
# directory ~6.7 KB in, so a random name moves the cache break there and every cell
# rewrites ~74k tokens instead of reading them from the previous cell of the same task.
# mkdir is the lock: cells run one at a time, and a leftover folder from a killed cell
# must be removed by hand.
tmp="$(cd "${TMPDIR:-/tmp}" && pwd -P)/helm-bench-cell"
mkdir "$tmp" 2>/dev/null || { echo "cell.sh: $tmp exists (another cell running, or left by a killed one: remove it)" >&2; tmp=""; exit 1; }
proj="$tmp/bench-project"
bash "$HERE/fixture.sh" "$task" "$proj" >/dev/null || { echo "cell.sh: fixture build failed" >&2; exit 1; }

# (2) where the worker finds dispatch-task.sh --mark-done (D-17)
mkdir -p "$proj/.claude" && printf '%s\n' "$tree" > "$proj/.claude/orchestrator-root" || exit 1

# (3) the private tmux server; every tmux call below goes through $sock
sock="bench-$$-$RANDOM"
export ORCH_TMUX_SOCKET="$sock"
unset TMUX
source "$tree/orchestration/lib/tmux-session.sh"
base="$(tmux_base_session_name "$proj")"
tmux_ensure_base_session "$base" shell "sleep 86400" || { echo "cell.sh: tmux base session failed" >&2; exit 1; }
tmux set-environment -g APPROVAL_GATE_DEADLINE_SECS "${BENCH_HOLD_SECS:-5}"
sockpath="$(tmux display-message -p '#{socket_path}' 2>/dev/null)"

# (4) the launch: the tree's own dispatch, nothing else
SECONDS=0
( cd "$proj" && ORCH_PROJECT_ROOT="$proj" DISPATCH_MODEL="$model" bash "$dispatch" "$label" "bench $task_id" ) >&2 \
  || { echo "cell.sh: dispatch failed for $label" >&2; exit 1; }

# (5) the task text, as the only inbox line
inbox="$proj/.claude/sessions/$label/inbox.jsonl"
source "$HERE/../../orchestration/lib/stream-json.sh"
stream_json_user_line "$(cat "$task/task.txt")" >> "$inbox" || exit 1

# (6) wait for the done event (only --mark-done writes it; the turn's result event,
# the one line that lists the models, comes after it), for the worker to go
# idle (a result event, then an out log quiet for BENCH_IDLE_SECS: a live worker
# may end its turn without --mark-done) or for the deadline
db="$proj/.claude/session-state.db"
outlog="$proj/.claude/sessions/$label/out.jsonl"
idle_secs="${BENCH_IDLE_SECS:-10}"
ended=timed-out
size=-1 quiet_since=$SECONDS
while [ "$SECONDS" -lt "$deadline" ]; do
  if [ "$(sqlite3 -readonly "$db" "SELECT last_event FROM sessions WHERE agent_id='$label';" 2>/dev/null)" = done ]; then
    ended=done
  fi
  # the last turn event must be a result: an earlier turn's result does not count
  [ "$ended" = done ] && grep -E '"type":"(result|assistant|user)"' "$outlog" 2>/dev/null | tail -n 1 | grep -q '"type":"result"' && break
  now="$(wc -c < "$outlog" 2>/dev/null | tr -d ' ')"
  if [ "$now" != "$size" ]; then size="$now"; quiet_since=$SECONDS; fi
  # done, but no result ever came: stop waiting after a long quiet
  [ "$ended" = done ] && [ $((SECONDS - quiet_since)) -ge $((idle_secs * 6)) ] && break
  if [ "$ended" != done ] && [ $((SECONDS - quiet_since)) -ge "$idle_secs" ] && grep -q '"type":"result"' "$outlog" 2>/dev/null; then
    ended=idle
    break
  fi
  sleep 0.5
done

# (7) before anything is killed: keep the log, score the worktree as it stands
wall=$SECONDS
out="$proj/.claude/sessions/$label/out.jsonl"
copy="$scratch/$task_id-$rep.out.jsonl"
cp "$out" "$copy" || { echo "cell.sh: cannot copy the out log" >&2; exit 1; }
score="$(node "$HERE/score.js" "$proj/.claude/worktrees/$label" "$task")"
printf '%s' "$score" | jq -e '.total >= 0 and .passed >= 0' >/dev/null 2>&1 \
  || { echo "cell.sh: scorer printed no score: $score" >&2; exit 1; }

# Cost, tokens and turns come from the shared reader, this checkout's copy for
# every variant (one reader, one set of rates); none of that lives in the bench
# (D-09). A reader failure fails the cell: never a made-up zero cost.
spend="$(node "$HERE/../../orchestration/lib/session-spend.js" totals "$copy")" \
  || { echo "cell.sh: session-spend.js failed on $copy" >&2; exit 1; }
# fromjson? skips a partial last line left by a killed worker
models="$(jq -cRn '[inputs | fromjson? | objects | select(.type == "result") | (.modelUsage // {} | keys[])] | unique' "$copy")" || exit 1
version="$(jq -rRn '[inputs | fromjson? | objects | select(.type == "system" and .subtype == "init") | .claude_code_version][0] // "unknown"' "$copy")" || exit 1
rules="$proj/.claude/worker-rules.md"
if [ -f "$rules" ]; then fingerprint="$(shasum -a 256 "$rules" | cut -d' ' -f1)"; else fingerprint=none; fi

record="$(jq -cn --arg task "$task_id" --argjson rep "$rep" --argjson score "$score" \
  --argjson wall "$wall" --arg ended "$ended" --argjson spend "$spend" --argjson models "$models" \
  --arg version "$version" --arg fp "$fingerprint" \
  '{task:$task, rep:$rep, passed:$score.passed, total:$score.total, wallSecs:$wall, endedBy:$ended,
    costUsd:$spend.totalUsd, costComputable:$spend.computable, tokens:$spend.tokens, turns:$spend.results,
    models:$models, claudeVersion:$version, rulesFingerprint:$fp}')" || exit 1

# (8) teardown, then the one line of output
cleanup
printf '%s\n' "$record"
