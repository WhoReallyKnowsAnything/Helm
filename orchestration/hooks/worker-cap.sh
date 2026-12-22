#!/bin/bash
# worker-cap.sh — PreToolUse and UserPromptSubmit hook: hold a live worker before
# it spends past its cost cap, and give it a short budget note each turn.
# The cap is the worker's own (sessions.cap_usd) or its project's (project_cap).
# The decision is lib/cap-check.js's, read from the out log and its sidecar, so it
# works with the app closed (D-06, D-18). Anything that cannot be computed holds
# with scope=unknown, and the card then offers only Stop (D-11).
# Sessions that are not live workers, and workers with no cap at all, get no output.
#
# Outcomes: released (the cap was raised: no output, exit 0, never "allow" so the
# other hooks still decide), deny and deadline (a deny for PreToolUse, a block for
# UserPromptSubmit). Reasons are fixed text, never payload text. bash 3.2 safe.
# Registered behind worker-cap-wrapper.sh with timeout 900 and no onFailure.

INPUT=$(cat)
# Runs for every session on the machine: leave at once unless the payload names a worktree.
case "$INPUT" in */.claude/worktrees/*) ;; *) exit 0 ;; esac

NODE_BIN=$(command -v node 2>/dev/null)

# Fields from one node call (NUL separated); without node, or when it prints
# nothing usable, the same three fields by grep and sed on the payload text.
event=""; cwd=""; session_id=""; tool_name=""
if [[ -n "$NODE_BIN" ]]; then
  { IFS= read -r -d '' event; IFS= read -r -d '' cwd; IFS= read -r -d '' session_id; IFS= read -r -d '' tool_name; } < <(
    printf '%s' "$INPUT" | "$NODE_BIN" -e "
      let d='';
      process.stdin.on('data',c=>d+=c);
      process.stdin.on('end',()=>{
        try{
          const p=JSON.parse(d), s=(v)=>typeof v==='string'?v:'';
          process.stdout.write(s(p.hook_event_name)+'\0'+s(p.cwd)+'\0'+s(p.session_id)+'\0'+s(p.tool_name)+'\0');
        }catch{}
      });
    " 2>/dev/null)
fi
sed_field() {
  printf '%s' "$INPUT" | grep -o '"'"$1"'"[[:space:]]*:[[:space:]]*"[^"\\]*"' | head -1 | sed 's/^[^:]*:[[:space:]]*"\(.*\)"$/\1/'
}
if [[ -z "$cwd" ]]; then
  event=$(sed_field hook_event_name); cwd=$(sed_field cwd); session_id=$(sed_field session_id); tool_name=$(sed_field tool_name)
fi

# cap_deny reason: the deny shape of the event; an unknown event gets the top-level
# block shape both events read. The reason is fixed text.
cap_deny() {
  case "$event" in
    PreToolUse) printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}' "$1" ;;
    *) printf '{"decision":"block","reason":"%s"}' "$1" ;;
  esac
}

case "$event" in PreToolUse|UserPromptSubmit|"") ;; *) exit 0 ;; esac
if [[ "$cwd" != /* ]]; then
  # Nothing to hold on: deny with a fixed reason, but only a payload with no readable event or one of ours.
  cap_deny "The cost-cap hook could not read this call's folder, so the call from a worker is denied."
  exit 0
fi
[[ -n "$event" ]] || exit 0
# The report tool is never held (Phase 3, REPORT-01): a capped worker can still say what is wrong.
# Exact tool_name field only, read after the cwd check above, and before any lookup or note.
[[ "$event" == PreToolUse && "$tool_name" == mcp__helm-report__report_problem ]] && exit 0

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." 2>/dev/null && pwd)/lib"
LIB_OK=""
source "$LIB_DIR/session-state.sh" 2>/dev/null \
  && source "$LIB_DIR/gate-hold.sh" 2>/dev/null \
  && declare -F find_live_worker gate_hold_run gate_hold_op_hash gate_hold_id_valid >/dev/null \
  && LIB_OK=1
if [[ -z "$LIB_OK" ]]; then
  cap_deny "The cost-cap hook libraries could not be loaded, so this call from a worker is denied. Restore orchestration/lib and retry."
  exit 0
fi

agent=""; WORKER_ROOT=""
if ! find_live_worker "$cwd" include-done; then
  # D-11, fail closed: in a worker worktree whose state db exists but cannot be read
  # (not SQLite, locked past the timeout) the lookup error is not "not a worker";
  # carry on with the worktree's name and let cap_read fail into the unknown-db hold.
  [[ "$cwd" == */.claude/worktrees/?* ]] || exit 0
  rest="${cwd#*/.claude/worktrees/}"; agent="${rest%%/*}"
  WORKER_ROOT="${cwd%%/.claude/worktrees/*}/.claude/worktrees/$agent"
  lookup_db="${cwd%%/.claude/worktrees/*}/.claude/session-state.db"
  [[ -s "$lookup_db" ]] && ! command sqlite3 -cmd ".timeout 5000" "$lookup_db" "SELECT 1 FROM sessions LIMIT 1;" >/dev/null 2>&1 || exit 0
fi
cd "$WORKER_ROOT" 2>/dev/null || exit 0
db=$(session_state_db_path 2>/dev/null) && [[ -s "$db" ]] || exit 0
PROJECT_ROOT=$(dirname "$(dirname "$db")")

# cap_read: the worker cap, the project cap and the seconds since the row was created,
# in one sqlite3 call. Returns 1 on any sqlite error. Run again by the release
# function, because a raise changes the caps.
CAP_HOLD_UNKNOWN_DB='cap: scope=unknown spend=0.00 margin=0.00 cap=none why=no-database'
CAP_HOLD_UNKNOWN='cap: scope=unknown spend=0.00 margin=0.00 cap=none why=check-failed'
cap_read() {
  local row
  row=$(command sqlite3 -cmd ".timeout 5000" "$db" \
    "SELECT COALESCE(cap_usd,''), COALESCE((SELECT cap_usd FROM project_cap WHERE id = 1),''), MAX(0, CAST(strftime('%s','now') - strftime('%s', created_at) AS INTEGER)) FROM sessions WHERE agent_id = '$(session_state_sql_escape "$agent")';" 2>/dev/null) || return 1
  IFS='|' read -r wcap pcap elapsed <<< "$row"
  [[ "$elapsed" =~ ^[0-9]+$ ]] || return 1
}

# cap_check event: runs cap-check.js and sets check_decision, check_op, check_note.
# An unreadable answer is a hold with the fixed check-failed op, never an ok.
cap_check() {
  local out op_re='^cap: scope=(worker|project|unknown) spend=[0-9]+\.[0-9][0-9] margin=[0-9]+\.[0-9][0-9] cap=([0-9]+\.[0-9][0-9]|none) why=[a-z-]+$'
  local note_re='^Budget: [-A-Za-z0-9 .,$()]*$'
  check_decision=hold; check_op="$CAP_HOLD_UNKNOWN"; check_note=""
  [[ -n "$NODE_BIN" ]] || return 1
  out=$("$NODE_BIN" "$LIB_DIR/cap-check.js" --root "$PROJECT_ROOT" --label "$agent" --event "$1" \
    --worker-cap "${wcap:-none}" --project-cap "${pcap:-none}" --elapsed "$elapsed" 2>/dev/null) || return 1
  case "$out" in
    *'"decision":"ok"'*) check_decision=ok ;;
    *'"decision":"hold"'*)
      local op
      op=$(printf '%s' "$out" | sed -n 's/.*"op":"\([^"]*\)".*/\1/p')
      [[ "$op" =~ $op_re ]] && check_op="$op"
      return 0 ;;
    *) return 1 ;;
  esac
  check_note=$(printf '%s' "$out" | sed -n 's/.*"note":"\([^"]*\)".*/\1/p')
  [[ "$check_note" =~ $note_re ]] || check_note=""
  return 0
}

# cap_released: the hold function's release test. Re-reads the caps and re-runs the
# check as Recheck; only an ok releases. Without node it never does.
cap_released() {
  cap_read && cap_check Recheck && [[ "$check_decision" == ok ]]
}

# cap_note: print the turn note when the check gave one, as additionalContext of the
# event. No permissionDecision: this hook never approves a call.
cap_note() {
  [[ -n "$check_note" ]] || return 0
  printf '{"hookSpecificOutput":{"hookEventName":"%s","additionalContext":"%s"}}' "$event" "$check_note"
}

wcap=""; pcap=""; elapsed=0; check_decision=ok; check_op=""; check_note=""
if cap_read; then
  [[ -n "$wcap" || -n "$pcap" ]] || exit 0
  cap_check "$event"
else
  check_decision=hold; check_op="$CAP_HOLD_UNKNOWN_DB"
fi

if [[ "$check_decision" == ok ]]; then
  cap_note
  exit 0
fi

# Hold. The id is cap- plus the sanitized session id plus a nonce.
sid="${session_id//[^A-Za-z0-9_-]/_}"; sid="${sid:0:60}"; [[ -n "$sid" ]] || sid=nosession
hold_id="cap-$sid-$$-$RANDOM-$(date +%s)"
hold_dir=$(gate_hold_dir 2>/dev/null)
if ! gate_hold_id_valid "$hold_id" || [[ -z "$hold_dir" ]]; then
  cap_deny "The cost-cap hold could not be set up, so this call was denied. Try again to ask again."
  exit 0
fi
op_text="${check_op#cap: }"
op_hash=$(gate_hold_op_hash cap "$op_text")
limit="${CAP_HOLD_DEADLINE_SECS:-600}"
[[ "$limit" =~ ^[0-9]+$ ]] || limit=600

gate_hold_run "$hold_dir" "$hold_id" "$agent" "$op_hash" "$cwd" cap "$op_text" "$limit" cap_released \
  || { cap_deny "The cost-cap hold could not be recorded, so this call was denied. Try again to ask again."; exit 0; }
case "$GATE_HOLD_OUTCOME" in
  released)
    # The cap was raised: run the call, and give the turn note when it is due.
    if cap_read && cap_check "$event" && [[ "$check_decision" == ok ]]; then cap_note; fi ;;
  deny)
    cap_deny "Stopped from Helm: this worker was stopped at its cost cap." ;;
  deadline)
    cap_deny "The cost-cap hold timed out after $limit seconds with no raise or stop, so this call was denied. Try again to ask again." ;;
  *)
    cap_deny "A cost-cap hold ends by raising the cap or stopping the worker, so this call was denied." ;;
esac
exit 0
