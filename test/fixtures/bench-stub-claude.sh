#!/bin/bash
# test/fixtures/bench-stub-claude.sh
# Stands in for `claude` on PATH in the bench tests (D-21). Spends nothing.
#   claude update      exits 0, silent (dispatch's window command runs it)
#   claude --version   prints one fixed line
#   otherwise          a headless worker: reads --name and --model, writes an
#                      init event, then for each stdin line (the task text) it
#                      copies the matching task's reference/ over the current
#                      directory (the worker's worktree), writes one result
#                      event and, unless STUB_NO_DONE=1, runs --mark-done the
#                      way the worker prompt tells a real worker to.
# Env: STUB_TASKS_DIR (folder of task folders), STUB_ARGS_DIR (append the launch
# arguments to a file named for the label), STUB_NO_DONE, STUB_DONE_FIRST (mark
# done inside the turn, then write the result event, as a live worker does).

case "${1:-}" in
  update) exit 0 ;;
  --version) echo '9.9.9-stub (Claude Code)'; exit 0 ;;
esac

label="" model="" prev=""
for a in "$@"; do
  case "$prev" in
    --name) label="$a" ;;
    --model) model="$a" ;;
  esac
  prev="$a"
done

if [ -n "${STUB_ARGS_DIR:-}" ]; then
  { echo '--launch--'; printf '%s\n' "$@"; } >> "$STUB_ARGS_DIR/$label"
  pwd -P >> "$STUB_ARGS_DIR/$label.cwd"
fi

case "$model" in
  opus) mid=claude-opus-5-5 ;;
  sonnet|'sonnet[1m]') mid=claude-sonnet-5-5 ;;
  *) mid="$model" ;;
esac
sid="stub-$$"

jq -cn --arg m "$mid" --arg s "$sid" \
  '{type:"system",subtype:"init",claude_code_version:"9.9.9-stub",model:$m,session_id:$s}'

# the worker prompt's way: project root = parent of the git common dir
mark_done() {
  local common proj orch
  common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  proj="$(cd "$common/.." 2>/dev/null && pwd)"
  orch="$(cat "$proj/.claude/orchestrator-root" 2>/dev/null)"
  "$orch/orchestration/lib/dispatch-task.sh" --mark-done "$label" >&2
}

while IFS= read -r line; do
  text="$(printf '%s' "$line" | jq -r '.message.content // empty' 2>/dev/null)"
  [ -n "$text" ] || continue
  for d in "${STUB_TASKS_DIR:-/nonexistent}"/*/; do
    if [ -f "$d/task.txt" ] && [ "$(cat "$d/task.txt")" = "$text" ]; then
      cp -R "$d/reference/." .
      break
    fi
  done
  [ "${STUB_DONE_FIRST:-}" != 1 ] || { echo '{"type":"result","subtype":"success","modelUsage":{}}'; echo '{"type":"user"}'; mark_done; sleep 2; }
  jq -cn --arg m "$mid" --arg s "$sid" '
    {inputTokens:1000,outputTokens:200,cacheReadInputTokens:3000,cacheCreationInputTokens:500,
     cacheCreationEphemeral5mInputTokens:500,cacheCreationEphemeral1hInputTokens:0,costUSD:0.02} as $mu
    | {type:"result",subtype:"success",is_error:false,session_id:$s,num_turns:1,result:"done",
       total_cost_usd:0.02,
       usage:{input_tokens:1000,output_tokens:200,cache_read_input_tokens:3000,cache_creation_input_tokens:500,
              cache_creation:{ephemeral_5m_input_tokens:500,ephemeral_1h_input_tokens:0}},
       modelUsage:{($m):$mu},model_usage_since_last_result:{($m):$mu}}'
  [ "${STUB_NO_DONE:-}" = 1 ] || [ "${STUB_DONE_FIRST:-}" = 1 ] || mark_done
done
