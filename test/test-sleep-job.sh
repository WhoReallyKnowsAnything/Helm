#!/bin/bash
# test/test-sleep-job.sh
# The sleep job against a scratch HOME with a stub launchctl (and, further down, a stub claude).
# No live model call. The orchestration folder is copied to a path with a space, so quoting is exercised.
# Plain bash, no framework. Never touches the real ~/.claude or ~/Library.

set -u

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

SCRATCH=$(mktemp -d) || { echo "FAIL: no scratch dir"; exit 1; }
SCRATCH=$(cd "$SCRATCH" && pwd -P)
cleanup() { cd / && rm -rf "$SCRATCH"; }
trap cleanup EXIT

export HOME="$SCRATCH/home"
mkdir -p "$HOME" "$SCRATCH/bin" "$SCRATCH/Helm Support"
[ "$HOME" = "$SCRATCH/home" ] && [ -d "$SCRATCH" ] || { echo "FAIL: HOME is not the scratch folder; refusing to run"; exit 1; }

export HELM_SUPPORT_DIR="$SCRATCH/Helm Support"
# Set for every job run, so a PROJECTS_DIR of the caller's shell never reaches the job.
export PROJECTS_DIR="$SCRATCH/projects"
ORCH="$HELM_SUPPORT_DIR/orchestration"
cp -R "$REPO_ROOT/orchestration" "$ORCH"

LOG="$SCRATCH/launchctl.log"
: > "$LOG"
printf '#!/bin/bash\necho "$@" >> "%s"\n[ "$1" = print ] && exit 1\nexit 0\n' "$LOG" > "$SCRATCH/bin/launchctl"
chmod +x "$SCRATCH/bin/launchctl"
export PATH="$SCRATCH/bin:$PATH"

SLEEP_LABEL="io.github.whoreallyknowsanything.helm.sleep-job"
SLEEP_PL="$HOME/Library/LaunchAgents/$SLEEP_LABEL.plist"
# install [flag...]: run the copied install.sh; leaves $RC, $OUT and the calls of this run alone in $LOG.
install() { : > "$LOG"; OUT=$(bash "$ORCH/install.sh" "$@" 2>&1); RC=$?; }
sleep_calls() { grep -c 'sleep-job' "$LOG"; }

echo "test-sleep-job"

# --- install.sh: the opt-in ---
install
{ [ "$RC" = 0 ] && [ ! -e "$SLEEP_PL" ] && [ "$(sleep_calls)" = 0 ]; } \
  && pass "install default: no sleep plist, no launchctl call naming it" || fail "install default: rc=$RC $OUT $(cat "$LOG")"

install --sleep-job
{ [ "$RC" = 0 ] && plutil -lint "$SLEEP_PL" >/dev/null 2>&1 \
  && grep -qF "$ORCH/lib/sleep-job.sh" "$SLEEP_PL" && grep -qF "$HOME/.claude/logs/sleep-job-launchd.log" "$SLEEP_PL" \
  && ! grep -q '/Users/\|@ORCH_DIR@\|@HOME@' "$SLEEP_PL" \
  && [ "$(grep 'sleep-job' "$LOG" | awk '{print $1}' | tr '\n' ' ')" = "bootout bootstrap " ]; } \
  && pass "install opt-in: plist rendered with scratch paths, bootout then bootstrap" || fail "install opt-in: rc=$RC $OUT $(cat "$LOG")"

SUM=$(shasum "$SLEEP_PL" 2>/dev/null)
install
{ [ "$RC" = 0 ] && [ -n "$SUM" ] && [ "$(shasum "$SLEEP_PL" 2>/dev/null)" = "$SUM" ] && [ "$(sleep_calls)" = 0 ]; } \
  && pass "install re-run: a plain run leaves the installed agent alone" || fail "install re-run: rc=$RC $OUT $(cat "$LOG")"

install --no-sleep-job
{ [ "$RC" = 0 ] && [ ! -e "$SLEEP_PL" ] && grep -q "^bootout .*$SLEEP_LABEL" "$LOG" && [ "$(sleep_calls)" = 1 ]; } \
  && pass "install opt-out: boots out and deletes the plist" || fail "install opt-out: rc=$RC $OUT $(cat "$LOG")"

install --no-sleep-job
{ [ "$RC" = 0 ] && [ "$(sleep_calls)" = 0 ]; } \
  && pass "install repeat opt-out: no launchctl call" || fail "install repeat opt-out: rc=$RC $OUT $(cat "$LOG")"

install --sleep-job --no-sleep-job
{ [ "$RC" = 2 ] && [ ! -e "$SLEEP_PL" ] && [ ! -s "$LOG" ] && [ "$(printf '%s\n' "$OUT" | grep -c .)" = 1 ] \
  && case "$OUT" in *--sleep-job*--no-sleep-job*) true ;; *) false ;; esac; } \
  && pass "install both flags: exit 2, one line naming both, nothing written" || fail "install both flags: rc=$RC $OUT"

# --- the job script: start guards ---
# The job sees only this PATH: the real node and sqlite3, a stub claude, and the system folders.
JOB_BIN="$SCRATCH/jobbin"
mkdir -p "$JOB_BIN"
for t in node sqlite3; do ln -s "$(command -v "$t")" "$JOB_BIN/$t"; done
stub_claude() { printf '#!/bin/bash\nexit 0\n' > "$JOB_BIN/claude"; chmod +x "$JOB_BIN/claude"; }
stub_claude
# job: run the copied script under macOS bash 3.2; leaves $RC and $OUT.
job() { OUT=$(PATH="$JOB_BIN:/usr/bin:/bin" /bin/bash "$ORCH/lib/sleep-job.sh" 2>&1); RC=$?; }
# Every path and file checksum the job could reach.
# Less the two side files SQLite itself makes beside a database it only reads.
reachable() { find "$HOME" "$HELM_SUPPORT_DIR" "$PROJECTS_DIR" ! -name '*.db-shm' ! -name '*.db-wal' "$@" 2>/dev/null; }
snapshot() { reachable | sort; reachable -type f -exec shasum {} + | sort; }
# job_is_inert NAME EXPECTED_OUTPUT: run the job; it must exit 0, say exactly that and change nothing.
job_is_inert() {
  local before
  before=$(snapshot)
  job
  { [ "$RC" = 0 ] && [ "$OUT" = "$2" ] && [ "$(snapshot)" = "$before" ]; } && pass "$1" || fail "$1: rc=$RC [$OUT]"
}

rm -f "$SLEEP_PL"
job_is_inert "job off: no plist, exit 0, silent, nothing written" ""

: > "$SLEEP_PL" # the switch is the file's existence
rm "$JOB_BIN/claude"
job_is_inert "tool missing: claude" "sleep-job: claude not found"
stub_claude
mv "$JOB_BIN/node" "$SCRATCH/node.off"
job_is_inert "tool missing: node" "sleep-job: node not found"
mv "$SCRATCH/node.off" "$JOB_BIN/node"

# --- the job script: run lock ---
LOCK="$HELM_SUPPORT_DIR/sleep-job.lock"
# lock_with PID: leave a lock behind as another run would; "" leaves the pid file empty.
lock_with() { rm -rf "$LOCK"; mkdir "$LOCK"; printf '%s' "$1" > "$LOCK/pid"; }
# job_releases NAME: run the job; it must exit 0, say nothing and leave no lock of either kind.
job_releases() {
  job
  { [ "$RC" = 0 ] && [ -z "$OUT" ] && [ ! -e "$LOCK" ] && [ ! -e "$LOCK.reclaim" ]; } && pass "$1" || fail "$1: rc=$RC [$OUT]"
}
sleep 0 & DEAD_PID=$!
wait "$DEAD_PID"

job_releases "free lock: none left behind"
lock_with "$$" # this shell: a real running pid
job_is_inert "held lock: a live owner keeps it" ""
lock_with "$DEAD_PID"
job_releases "dead lock: reclaimed and released"
lock_with "$DEAD_PID"
mkdir "$LOCK.reclaim"
job_is_inert "dead lock: a reclaim already in progress keeps this run out" ""
touch -t "$(date -v-31M +%Y%m%d%H%M)" "$LOCK.reclaim"
job # clears the abandoned reclaim; the next run takes the lock over
job_releases "dead lock: an abandoned reclaim does not stop later runs"
lock_with ""
job_is_inert "empty lock: a new one counts as held" ""
touch -t "$(date -v-31M +%Y%m%d%H%M)" "$LOCK"
job_releases "empty lock: over 30 minutes old is reclaimed"

# --- the job script: which sessions it reads ---
# Fixtures: projects under $PROJECTS_DIR, made the way a dispatch makes their database.
fresh() { rm -rf "$PROJECTS_DIR" "$HOME/.claude"; mkdir -p "$PROJECTS_DIR" "$HOME/.claude"; }
memory_of() { echo "$HOME/.claude/projects/$(printf '%s' "$1" | sed 's/[^A-Za-z0-9]/-/g')/memory"; }
# project NAME: a git project with a state database and a memory folder; leaves its path in $P.
project() {
  P="$PROJECTS_DIR/$1"
  git init -q "$P" && bash "$ORCH/init/init-state-store.sh" "$P" >/dev/null && mkdir -p "$(memory_of "$P")"
}
sql() { sqlite3 -safe "$P/.claude/session-state.db" "$1"; }
row() { sql "INSERT INTO sessions (agent_id, worktree_path, status) VALUES ('$1', '$P/wt/$1', '$2');"; }
log_of() { echo "$P/.claude/sessions/$1/out.jsonl"; }
user_line() { printf '{"type":"user","message":{"role":"user","content":"%s"}}\n' "$1"; }
assistant_line() { printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"%s"}]}}\n' "$1"; }
tool_line() { printf '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"%s"}]}}\n' "$1"; }
result_line() { printf '{"type":"result","subtype":"success","result":"%s"}\n' "$1"; }
# session LABEL [STATUS]: a row and a log with one line of each role.
session() {
  row "$1" "${2:-merged}"
  mkdir -p "$(dirname "$(log_of "$1")")"
  { user_line "u-$1"; assistant_line "a-$1"; result_line "r-$1"; } > "$(log_of "$1")"
}
# The stub claude: records each call's directory, arguments and input in $STUB, then answers with
# reply-<n>.json from there. It exits 1 on a `fail` file or a missing reply.
STUB="$SCRATCH/stub"
cat > "$JOB_BIN/claude" <<EOF
#!/bin/bash
d="$STUB"
n=\$(( \$(cat "\$d/count" 2>/dev/null || echo 0) + 1 )); echo "\$n" > "\$d/count"
pwd -P > "\$d/pwd-\$n"
printf '%s\n' "\$@" > "\$d/argv-\$n"
cat > "\$d/stdin-\$n"
[ -e "\$d/hook" ] && . "\$d/hook" # what a test has happen during a call
[ -e "\$d/fail" ] && exit 1
cat "\$d/reply-\$n.json" 2>/dev/null || exit 1
EOF
new_stub() { rm -rf "$STUB"; mkdir -p "$STUB"; }
new_stub
# The job's lines less those of the calls, which all fail while the stub has no reply.
reads() { printf '%s\n' "$OUT" | grep -v ': call failed ('; }
# selects NAME EXPECTED_OUTPUT: what the job says it reads, with nothing written.
selects() {
  local before
  before=$(snapshot)
  job
  { [ "$RC" = 0 ] && [ "$(reads)" = "$2" ] && [ "$(snapshot)" = "$before" ]; } && pass "$1" || fail "$1: rc=$RC [$OUT]"
}
# job_says NAME EXPECTED_OUTPUT: as selects, for a run that may write (sidecars, cursors).
job_says() {
  job
  { [ "$RC" = 0 ] && [ "$(reads)" = "$2" ]; } && pass "$1" || fail "$1: rc=$RC [$OUT]"
}
to_read() { echo "sleep-job: $1: $2 session(s) to read"; }
skipped() { echo "sleep-job: $1: skipped ($2)"; }

fresh; project p
session good
row nolog merged
session busy running
session gone dead
row a/b merged; mkdir -p "$P/.claude/sessions/a/b"; user_line x > "$(log_of a/b)"
row linked merged; mkdir -p "$P/.claude/sessions/linked"; ln -s "$(log_of good)" "$(log_of linked)"
selects "select: only a merged session with its own log file" "$(to_read p 1)"

rmdir "$(memory_of "$P")"
selects "select: no memory folder skips the project and creates none" "$(skipped p 'no memory folder')"
fresh; project p; session good
echo '{"autoMemoryEnabled": false}' > "$P/.claude/settings.json"
selects "select: auto-memory off in the project's settings" "$(skipped p 'auto-memory off')"
rm "$P/.claude/settings.json"
echo '{"autoMemoryEnabled": false}' > "$HOME/.claude/settings.json"
selects "select: auto-memory off in the user's settings" "$(skipped p 'auto-memory off')"
echo '{"autoMemoryEnabled": true}' > "$P/.claude/settings.local.json"
selects "select: the project's local settings outrank the user's" "$(to_read p 1)"

fresh; mkdir -p "$PROJECTS_DIR/plain/.claude" "$PROJECTS_DIR/.hidden/.claude"; : > "$PROJECTS_DIR/file"
: > "$PROJECTS_DIR/.hidden/.claude/session-state.db"
selects "select: a folder without a database, a hidden one and a file are silent" ""

fresh; project p; session good
mkdir "$P/.claude/sleep-job"
for bad in '{"cursors":' '[1]' '{"proposals":[]}'; do
  printf '%s' "$bad" > "$P/.claude/sleep-job/proposals.json"
  selects "select: $bad as the state file is left alone" "$(skipped p 'unreadable state')"
done

# cursor ID OFFSET: the state a former run would have left for session good.
cursor() { printf '{"version":1,"cursors":{"good":{"id":"%s","offset":%s}},"proposals":{}}' "$1" "$2" > "$P/.claude/sleep-job/proposals.json"; }
ID=$(stat -f '%d:%i' "$(log_of good)"); SIZE=$(stat -f '%z' "$(log_of good)")
cursor "$ID" "$SIZE"
selects "select: a cursor at the end of the log reads nothing" ""
cursor "$ID" $((SIZE + 50))
selects "select: a shrunk log is read from the start" "$(to_read p 1)"
cursor "1:1" "$SIZE"
selects "select: a replaced log is read from the start" "$(to_read p 1)"

fresh; project p; row tools merged; mkdir -p "$P/.claude/sessions/tools"; tool_line body > "$(log_of tools)"
job_says "select: a log of tool results only has nothing to read" ""

fresh; project p; session good; session locked
chmod 000 "$(log_of locked)"
OUT_WANT="sleep-job: p: locked: unreadable log"
new_stub; job
{ [ "$RC" = 0 ] && [ "$OUT" = "$OUT_WANT" ] && [ ! -e "$P/.claude/sleep-job" ] && [ ! -e "$STUB/count" ]; } \
  && pass "select: an unreadable log ends the project's run with no state" || fail "select unreadable: rc=$RC [$OUT]"
chmod 600 "$(log_of locked)"

fresh; project p; for i in 0 1 2 3 4 5 6 7 8 9; do session "s$i"; done
selects "select: at most 8 sessions in a run" "$(to_read p 8)"
fresh; project p; for i in 0 1 2 3 4; do session "s$i"; done
project q; for i in 0 1 2 3 4; do session "s$i"; done
selects "select: the limit of 8 spans projects" "$(to_read p 5; to_read q 3)"

# --- the job script: the project cap ---
# A session whose log prices at 0.50 under the shipped table.
priced_line() { printf '{"type":"result","subtype":"success","result":"r","total_cost_usd":0.5,"model_usage_since_last_result":{"claude-sonnet-5-5":{"inputTokens":20,"outputTokens":400,"cacheReadInputTokens":0,"cacheCreationInputTokens":0,"costUSD":0.5}}}\n'; }
priced() { session "$1"; priced_line >> "$(log_of "$1")"; sed -i '' '/"result":"r-/d' "$(log_of "$1")"; }
cap() { sql "INSERT OR REPLACE INTO project_cap (id, cap_usd) VALUES (1, $1);"; }
own_spend() { mkdir -p "$P/.claude/sleep-job"; printf '{"version":1,"totalUsd":%s,"calls":1}' "$1" > "$P/.claude/sleep-job/spend.json"; }
NO_ROOM="$(skipped p 'no room under the project cap')"

fresh; project p; priced one; mkdir "$P/.claude/sessions/aaa" # a folder with no spend in it
cap 0.01; job_says "cap: a total over the cap skips the project" "$NO_ROOM"
cap 100; job_says "cap: a cap with room reads the sessions" "$(to_read p 1)"
sql "DELETE FROM project_cap;"; job_says "cap: no cap row means no cap" "$(to_read p 1)"
sql "DROP TABLE project_cap;"; job_says "cap: no cap table means no cap" "$(to_read p 1)"

fresh; project p; priced one; cap 0.60
job_says "cap: 0.50 of sessions leaves room under 0.60" "$(to_read p 1)"
own_spend 0.20; job_says "cap: the job's own spend counts" "$NO_ROOM"
own_spend '"x"'; job_says "cap: a spend file that cannot be read is not overwritten" "$(skipped p 'unreadable state')"

fresh; project p; session nousage; cap 100
job_says "cap: sessions none of which can be priced spend nothing" "$(skipped p 'cap unreadable')"

fresh; project p; session good
echo 'not a database' > "$P/.claude/session-state.db"; rm -f "$P/.claude/session-state.db"-*
job_says "cap: a database that cannot be read spends nothing" "$(skipped p 'cap unreadable')"

# --- the job script: the model call ---
# reply N RESULT [MODEL]: the --output-format json result of call N.
reply() {
  node -e 'const [out, result, model] = process.argv.slice(1);
    const usage = { inputTokens: 10, outputTokens: 20, cacheReadInputTokens: 0, cacheCreationInputTokens: 0, costUSD: 0.0007 };
    require("fs").writeFileSync(out, JSON.stringify({ type: "result", is_error: false, result, total_cost_usd: 0.0007, modelUsage: { [model]: usage } }));' \
    "$STUB/reply-$1.json" "$2" "${3:-claude-haiku-5-5}"
}
logsums() { find "$PROJECTS_DIR" -name out.jsonl -exec shasum {} + | sort; }
calls() { cat "$STUB/count" 2>/dev/null || echo 0; }
spent() { node -e 'const s = require(process.argv[1]); process.exit(Math.abs(s.totalUsd - process.argv[2]) < 1e-9 && s.calls === Number(process.argv[3]) ? 0 : 1)' "$P/.claude/sleep-job/spend.json" "$1" "$2" 2>/dev/null; }
EMPTY='{"proposals":[]}'

fresh; project p; session one; session two
{ tool_line TOOLBODY
  echo '{"type":"assistant","message":{"content":[{"type":"thinking","thinking":"THINKING"}]}}'
  echo '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"PARTIAL"}}}'
} >> "$(log_of one)"
new_stub; reply 1 "$EMPTY"; reply 2 "$EMPTY"
BEFORE=$(logsums); job
[ "$(cat "$STUB/argv-1")" = "$(printf '%s\n' -p --model haiku --output-format json --no-session-persistence --tools '' --disable-slash-commands --setting-sources '' --strict-mcp-config)" ] \
  && pass "call: exactly the D-14 flags and no user MCP servers" || fail "call argv: $(tr '\n' ' ' < "$STUB/argv-1")"
[ "$(cat "$STUB/pwd-1")" = "$(cd /tmp && pwd -P)" ] && pass "call: run from /tmp" || fail "call pwd: $(cat "$STUB/pwd-1")"
{ grep -q 'u-one' "$STUB/stdin-1" && grep -q 'a-one' "$STUB/stdin-1" && grep -q 'r-one' "$STUB/stdin-1" \
  && ! grep -q 'TOOLBODY\|THINKING\|PARTIAL' "$STUB/stdin-1"; } \
  && pass "call: only user, assistant and result text is sent" || fail "call stdin: $(cat "$STUB/stdin-1")"
{ [ "$(calls)" = 2 ] && spent 0.0014 2; } && pass "call: each call's cost is added to the job's spend" || fail "call spend: $(calls) calls, $OUT"
[ "$(logsums)" = "$BEFORE" ] && pass "call: no out log changes" || fail "call: a log changed"

for case in unpriced failing; do
  fresh; project p; session one; session two; new_stub
  if [ "$case" = unpriced ]; then reply 1 "$EMPTY" claude-unknown-9; WHY='no price for claude-unknown-9'; else : > "$STUB/fail"; WHY='exit 1'; fi
  job
  { [ "$RC" = 0 ] && [ "$(calls)" = 1 ] && [ ! -e "$P/.claude/sleep-job" ] \
    && printf '%s\n' "$OUT" | grep -qxF "sleep-job: p: one: call failed ($WHY)"; } \
    && pass "call: an $case call records nothing and ends the project's run" || fail "call $case: calls=$(calls) $OUT"
done

# --- the job script: the reply ---
said() { printf '%s\n' "$OUT" | grep -qxF "sleep-job: p: $1"; }
for bad in 'no, thanks' '{"notes":[]}'; do
  fresh; project p; session one; new_stub; reply 1 "$bad"
  BEFORE=$(logsums); job
  { [ "$RC" = 0 ] && said 'one: call failed (reply is not a proposals list)' && spent 0.0007 1 && [ "$(calls)" = 1 ] \
    && [ "$(logsums)" = "$BEFORE" ] && [ ! -e "$P/.claude/sleep-job/proposals.json" ]; } \
    && pass "reply: $bad is a failed call whose cost is kept" || fail "reply $bad: $OUT"
done

# entry ID TEXT: one proposal of a reply.
entry() { printf '{"id":"%s","text":"%s"}' "$1" "$2"; }
list() { local IFS=,; printf '{"proposals":[%s]}' "$*"; }
fresh; project p; session one; session two; new_stub
reply 1 "$(list "$(entry ../x t)" "$(entry 'A B' t)" "$(entry empty '   ')" null "$(entry ok t)" "$(entry ok again)")"
SEVEN=(); for i in 1 2 3 4 5 6 7; do SEVEN+=("$(entry "id-$i" t)"); done
reply 2 "$(printf '```json\n%s\n```' "$(list "${SEVEN[@]}")")"
BEFORE=$(logsums); job
{ said 'one: 1 proposal(s)' && [ "$(logsums)" = "$BEFORE" ]; } \
  && pass "reply: invalid ids, repeats and empty texts are dropped" || fail "reply cleaning: $OUT"
said 'two: 5 proposal(s)' && pass "reply: a fenced reply gives at most 5" || fail "reply limit: $OUT"

# --- the job script: proposals and cursors ---
# state_is EXPR: EXPR holds for the state file `s`; key(l) is session l's key, at(l) is true when
# its cursor sits at the end of its log.
state_is() {
  node -e 'const fs = require("fs"); const [file, expr, dir] = process.argv.slice(1);
    const s = JSON.parse(fs.readFileSync(file));
    const st = (l) => fs.statSync(`${dir}/${l}/out.jsonl`);
    const id = (l) => `${st(l).dev}:${st(l).ino}`;
    const key = (l) => `${l}@${id(l)}`;
    const at = (l) => s.cursors[l].id === id(l) && s.cursors[l].offset === st(l).size;
    const iso = (d) => new Date(d).toISOString() === d;
    process.exit(eval(expr) ? 0 : 1);' "$P/.claude/sleep-job/proposals.json" "$1" "$P/.claude/sessions" 2>/dev/null
}
kept() { cat "$P/.claude/sleep-job/proposals.json" 2>/dev/null; }
sums() { shasum "$P/.claude/sleep-job/proposals.json" "$P/.claude/sleep-job/spend.json"; }

fresh; project p; session one; session two; new_stub
reply 1 "$(list "$(entry use-tabs 'Use tabs')" "$(entry run-lint 'Run lint')")"
reply 2 "$(list "$(entry use-tabs 'Tabs again')")"
BEFORE=$(logsums); job
state_is 's.version === 1 && s.proposals["use-tabs"].text === "Use tabs"
  && String(s.proposals["use-tabs"].sessions) === String([key("one"), key("two")])
  && s.proposals["run-lint"].text === "Run lint" && String(s.proposals["run-lint"].sessions) === key("one")
  && Object.values(s.proposals).every((p) => iso(p.firstSeen) && iso(p.lastSeen))' \
  && pass "keep: proposals count the distinct sessions they were seen in" || fail "keep proposals: $OUT $(kept)"
state_is 'at("one") && at("two")' && pass "keep: each cursor sits at its log's end" || fail "keep cursors: $(kept)"
grep -q '^use-tabs: Use tabs$' "$STUB/stdin-2" && pass "keep: the next call is told the recorded ids" || fail "keep known: $(cat "$STUB/stdin-2")"
{ spent 0.0014 2 && [ "$(logsums)" = "$BEFORE" ]; } && pass "keep: spend recorded, no out log changed" || fail "keep spend"
SUMS=$(sums); job
{ [ "$RC" = 0 ] && [ -z "$OUT" ] && [ "$(calls)" = 2 ] && [ "$(sums)" = "$SUMS" ]; } \
  && pass "keep: a second run calls nothing and changes nothing" || fail "keep rerun: $(calls) calls, $OUT"
user_line APPENDED >> "$(log_of one)"; reply 3 "$(list "$(entry use-tabs t)")"; job
{ grep -q '^user: APPENDED$' "$STUB/stdin-3" && ! grep -q 'u-one' "$STUB/stdin-3" \
  && state_is 's.proposals["use-tabs"].sessions.length === 2 && at("one")'; } \
  && pass "keep: only the new text is sent, and a session counts once" || fail "keep append: $OUT $(kept)"
user_line REDONE > "$(log_of one)"; reply 4 "$EMPTY"; job
{ grep -q '^user: REDONE$' "$STUB/stdin-4" && state_is 'at("one")'; } \
  && pass "keep: a shortened log is read again from the start" || fail "keep shortened: $OUT $(kept)"

fresh; project p; row big merged; mkdir -p "$P/.claude/sessions/big"; new_stub; reply 1 "$EMPTY"
PAD=$(printf 'x%.0s' {1..1990})
{ for i in {101..129}; do user_line "L$i $PAD pad56"; done; user_line "MARKER $PAD"; } > "$(log_of big)"
job
{ grep -q 'L101' "$STUB/stdin-1" && ! grep -q 'MARKER' "$STUB/stdin-1" && state_is 'at("big")'; } \
  && pass "keep: text past the per-call cap is dropped and the cursor passes it" || fail "keep cap: $OUT $(kept)"
job; [ "$(calls)" = 1 ] && pass "keep: the dropped rest is never sent" || fail "keep cap rerun: $(calls) calls"

fresh; project p; row tools merged; mkdir -p "$P/.claude/sessions/tools"; tool_line body > "$(log_of tools)"; new_stub; job
{ [ "$(calls)" = 0 ] && state_is 'at("tools")'; } && pass "keep: a session with no text moves its cursor with no call" || fail "keep tools: $OUT $(kept)"

fresh; project p; session one; session two; new_stub; reply 1 "$(list "$(entry use-tabs t)")"; job
state_is 'String(s.proposals["use-tabs"].sessions) === key("one") && at("one") && !("two" in s.cursors)' \
  && pass "keep: a failed call keeps the earlier sessions and leaves its own unread" || fail "keep failed: $OUT $(kept)"

fresh; project p; session one; new_stub
Z=$(printf 'z%.0s' {1..300})
reply 1 "$(list "$(entry long 'a\nb\u001b c '"$Z")" "$(entry long second)" "$(entry constructor t)")"; job
state_is 's.proposals.long.text === "a b c " + "z".repeat(194) && s.proposals.constructor.sessions.length === 1' \
  && pass "keep: a text is stored on one clean line of at most 200 characters" || fail "keep clean: $OUT $(kept)"

# --- the job script: promotion ---
# two_sessions [TEXT]: use-tabs is seen in both sessions, run-lint in one; leaves the memory folder in $M.
two_sessions() {
  fresh; project p; session one; session two; new_stub
  reply 1 "$(list "$(entry use-tabs "${1:-Use tabs}")" "$(entry run-lint 'Run lint')")"
  reply 2 "$(list "$(entry use-tabs 'Tabs again')")"
  M=$(memory_of "$P")
}
printf '%s\n' '---' 'name: sleep-use-tabs' 'description: "Use tabs"' 'metadata:' '  type: reference' \
  '  origin: helm-sleep-job' '---' 'Use tabs' > "$SCRATCH/note.want"
hash_of() { shasum -a 256 "$M/sleep-$1.md" | cut -d' ' -f1; }

two_sessions; job
{ [ "$RC" = 0 ] && said 'promoted use-tabs' && cmp -s "$SCRATCH/note.want" "$M/sleep-use-tabs.md"; } \
  && pass "promote: a proposal seen in two sessions becomes the marked note" || fail "promote note: rc=$RC [$OUT]"
state_is 's.notes["use-tabs"].file === "sleep-use-tabs.md" && s.notes["use-tabs"].hash === "'"$(hash_of use-tabs)"'"
  && iso(s.notes["use-tabs"].promotedAt)' && pass "promote: the note's hash is recorded" || fail "promote record: $(kept)"
{ [ ! -e "$M/sleep-run-lint.md" ] && state_is 's.proposals["run-lint"] && !("run-lint" in s.notes)'; } \
  && pass "promote: a proposal seen in one session becomes no note" || fail "promote single: $(kept)"
BEFORE=$(snapshot); job
{ [ "$RC" = 0 ] && [ -z "$OUT" ] && [ "$(snapshot)" = "$BEFORE" ]; } \
  && pass "promote: a second run changes nothing" || fail "promote rerun: rc=$RC [$OUT]"

two_sessions; echo mine > "$M/sleep-use-tabs.md"; job
{ said 'not promoted use-tabs (file exists)' && [ "$(cat "$M/sleep-use-tabs.md")" = mine ] && state_is '!("use-tabs" in s.notes)'; } \
  && pass "promote: a user's file of that name is left alone and not recorded" || fail "promote taken: [$OUT] $(kept)"

two_sessions; rmdir "$M"; job
{ [ "$RC" = 0 ] && said 'skipped (no memory folder)' && [ ! -e "$M" ]; } \
  && pass "promote: no memory folder means no note and no folder" || fail "promote no folder: [$OUT]"

# --- the job script: the MEMORY.md line ---
TABS_LINE='- [use-tabs](sleep-use-tabs.md) — Use tabs <!-- helm-sleep-job:use-tabs -->'
# index_is: MEMORY.md holds exactly the bytes on stdin.
index_is() { cmp -s - "$M/MEMORY.md"; }
index_has() { fail "$1: [$OUT] $(cat -v "$M/MEMORY.md" 2>&1)"; }

two_sessions; printf '# Index\n- [mine](mine.md) — mine\n' > "$M/MEMORY.md"; job
printf '# Index\n- [mine](mine.md) — mine\n%s\n' "$TABS_LINE" | index_is \
  && pass "index: one tagged line is appended for the promoted note only" || index_has "index append"
BEFORE=$(snapshot); job
{ [ "$RC" = 0 ] && [ "$(snapshot)" = "$BEFORE" ]; } && pass "index: a second run adds no second line" || index_has "index rerun"

two_sessions; printf 'crlf\r\ntrailing   \n\xff\xfe raw bytes\nno newline' > "$M/MEMORY.md"
cp "$M/MEMORY.md" "$SCRATCH/index.orig"; job
{ cat "$SCRATCH/index.orig"; printf '\n%s\n' "$TABS_LINE"; } | index_is \
  && pass "index: every former byte is kept, one newline added before the line" || index_has "index bytes"

two_sessions; job
printf '%s\n' "$TABS_LINE" | index_is && pass "index: a missing MEMORY.md holds just the line" || index_has "index created"

two_sessions; echo old > "$M/MEMORY.md"
printf '[ "$n" = 2 ] && echo "added mid-run" >> "%s"\n' "$M/MEMORY.md" > "$STUB/hook"; job
printf 'old\nadded mid-run\n%s\n' "$TABS_LINE" | index_is \
  && pass "index: a line written during the model call is kept" || index_has "index re-read"

Z=$(printf 'z%.0s' {1..150})
two_sessions "A <b> --> <!-- helm-sleep-job:run-lint --> $Z"; job
printf -- '- [use-tabs](sleep-use-tabs.md) — %s <!-- helm-sleep-job:use-tabs -->\n' \
  "A b -- !-- helm-sleep-job:run-lint -- ${Z:0:62}" | index_is \
  && pass "index: model text reaches the line without < or >, cut to 100 characters" || index_has "index guard"

two_sessions; rmdir "$M"; job
[ ! -e "$M" ] && pass "index: no memory folder means no MEMORY.md and no folder" || fail "index no folder: [$OUT]"

# --- the job script: expiry ---
OLD=$(date -u -v-31d +%Y-%m-%dT%H:%M:%SZ); RECENT=$(date -u -v-5d +%Y-%m-%dT%H:%M:%SZ)
# note ID [ORIGIN]: a note written by hand, the job's mark unless ORIGIN says otherwise.
note() { printf '%s\n' '---' "name: sleep-$1" 'description: "t"' 'metadata:' '  type: reference' "  origin: ${2:-helm-sleep-job}" '---' t > "$M/sleep-$1.md"; }
tagged() { printf -- '- [%s](sleep-%s.md) — t <!-- helm-sleep-job:%s -->' "$1" "$1" "$1"; }
# records ID LASTSEEN...: the state file with a proposal and a note record, hashed now, for each pair.
records() {
  local props=() notes=()
  while [ $# -gt 0 ]; do
    props+=("\"$1\":{\"text\":\"t\",\"sessions\":[\"a\",\"b\"],\"firstSeen\":\"$2\",\"lastSeen\":\"$2\"}")
    notes+=("\"$1\":{\"file\":\"sleep-$1.md\",\"hash\":\"$(hash_of "$1")\",\"promotedAt\":\"$2\"}")
    shift 2
  done
  mkdir -p "$P/.claude/sleep-job"
  ( IFS=,; printf '{"version":1,"cursors":{},"proposals":{%s},"notes":{%s}}\n' "${props[*]}" "${notes[*]}" ) > "$P/.claude/sleep-job/proposals.json"
}
memsum() { shasum "$M/sleep-$1.md" | cut -d' ' -f1; }
both_recorded() { state_is "s.notes[\"$1\"] && s.proposals[\"$1\"]"; }
both_dropped() { state_is "!(\"$1\" in s.notes) && !(\"$1\" in s.proposals)"; }

fresh; project p; new_stub; M=$(memory_of "$P")
for i in old recent edited gone; do note "$i"; done
note unmarked someone-else
note stray # marked, but no record
records old "$OLD" recent "$RECENT" edited "$OLD" gone "$OLD" unmarked "$OLD"
echo x >> "$M/sleep-edited.md"
rm "$M/sleep-gone.md"
index() { # index ID...: untagged lines around the tagged lines of these ids, no final newline
  printf '# Index\r\n- [mine](mine.md) — mine   \n'
  for i in "$@"; do printf '%s\n' "$(tagged "$i")"; done
  printf 'last <!-- helm-sleep-job:old --> not at the end'
}
index old recent edited gone unmarked stray > "$M/MEMORY.md"
KEPT_BEFORE="$(memsum recent) $(memsum edited) $(memsum unmarked) $(memsum stray)"
job
{ [ "$RC" = 0 ] && said 'expired old' && [ ! -e "$M/sleep-old.md" ] && both_dropped old; } \
  && pass "expire: a stale note that is as written is deleted with its records" || fail "expire old: rc=$RC [$OUT] $(kept)"
index recent edited unmarked stray | index_is \
  && pass "expire: only the expired ids' lines leave MEMORY.md" || index_has "expire lines"
{ [ "$(memsum recent) $(memsum edited) $(memsum unmarked) $(memsum stray)" = "$KEPT_BEFORE" ] && both_recorded recent; } \
  && pass "expire: a note seen 5 days ago stays" || fail "expire recent: [$OUT] $(kept)"
{ said 'kept edited (edited)' && both_recorded edited; } \
  && pass "expire: a stale note edited since stays with its records" || fail "expire edited: [$OUT] $(kept)"
{ said 'kept unmarked (edited)' && both_recorded unmarked; } \
  && pass "expire: a stale note without the mark stays" || fail "expire unmarked: [$OUT] $(kept)"
{ [ -e "$M/sleep-stray.md" ] && ! printf '%s\n' "$OUT" | grep -q stray; } \
  && pass "expire: a marked note with no record is never looked at" || fail "expire stray: [$OUT]"
{ said 'expired gone' && both_dropped gone; } \
  && pass "expire: a stale record whose note is gone loses its line and records" || fail "expire gone: [$OUT] $(kept)"

fresh; project p; M=$(memory_of "$P"); note recent; records recent "$RECENT"
printf '%s\n' "$(tagged recent)" > "$M/MEMORY.md"
job_is_inert "expire: with nothing stale no byte changes" ""

# --- the failure matrix on a populated project ---
LONG_AGO=$(date -u -v-40d +%Y-%m-%dT%H:%M:%SZ)
# populated: two unread sessions, one promoted note still current and one gone stale, the job's spend
# so far, untagged MEMORY.md lines and a user note; leaves the memory folder in $M.
populated() {
  fresh; project p; session one; session two; new_stub; M=$(memory_of "$P")
  note current; note stale; records current "$RECENT" stale "$LONG_AGO"; own_spend 0.10
  echo mine > "$M/mine.md"
  printf '# Index\n- [mine](mine.md) — mine\n%s\n%s\nmy last line\n' "$(tagged current)" "$(tagged stale)" > "$M/MEMORY.md"
}
# project_snapshot: the name and checksum of every file of the job's state, the memory folder and each
# session's out.jsonl. Not the spend-state.json the cap check caches beside a log.
project_snapshot() { find "$P/.claude/sleep-job" "$M" "$P/.claude/sessions" -type f ! -name spend-state.json -exec shasum {} + | sort -k2; }
# unchanged NAME EXPECTED_OUTPUT BEFORE: the last run exited 0, said exactly that and left every file,
# the stale note with them, as BEFORE.
unchanged() {
  { [ "$RC" = 0 ] && [ "$OUT" = "$2" ] && [ -e "$M/sleep-stale.md" ] && [ "$(project_snapshot)" = "$3" ]; } \
    && pass "state unchanged: $1" || fail "state unchanged: $1: rc=$RC [$OUT]"
}
# said_of_one WHY: the output of a run whose first call fails.
said_of_one() { printf '%s\n%s' "$(to_read p 2)" "sleep-job: p: one: call failed ($1)"; }

populated; : > "$STUB/fail"; BEFORE=$(project_snapshot); job
unchanged "claude exits 1" "$(said_of_one 'exit 1')" "$BEFORE"
populated; mv "$JOB_BIN/claude" "$SCRATCH/claude.off"; BEFORE=$(project_snapshot); job
unchanged "claude is not on PATH" "sleep-job: claude not found" "$BEFORE"
mv "$SCRATCH/claude.off" "$JOB_BIN/claude"
populated; mv "$JOB_BIN/node" "$SCRATCH/node.off"; BEFORE=$(project_snapshot); job
unchanged "node is not on PATH" "sleep-job: node not found" "$BEFORE"
mv "$SCRATCH/node.off" "$JOB_BIN/node"
populated; lock_with "$$"; BEFORE=$(project_snapshot); job
unchanged "a live process holds the lock" "" "$BEFORE"
rm -rf "$LOCK"
populated; priced three; cap 0.01; BEFORE=$(project_snapshot); job
unchanged "the project is at its cap" "$NO_ROOM" "$BEFORE"
populated; reply 1 "$EMPTY" claude-unknown-9; BEFORE=$(project_snapshot); job
unchanged "the reply names a model with no price" "$(said_of_one 'no price for claude-unknown-9')" "$BEFORE"
# a paid reply is recorded, so spend.json alone may differ, by that one cost
but_spend() { project_snapshot | grep -v '/spend\.json$'; }
populated; reply 1 'no, thanks'; BEFORE=$(but_spend); job
{ [ "$RC" = 0 ] && [ "$OUT" = "$(said_of_one 'reply is not a proposals list')" ] && [ -e "$M/sleep-stale.md" ] \
  && [ "$(but_spend)" = "$BEFORE" ] && spent 0.1007 2; } \
  && pass "state unchanged but the paid cost, counted once: the reply is not JSON" || fail "state unchanged: not JSON: rc=$RC [$OUT]"
populated; BEFORE=$(project_snapshot); chmod 000 "$(log_of two)"; job
chmod 600 "$(log_of two)" # before the snapshot, which has to read it
unchanged "a session log is unreadable" "sleep-job: p: two: unreadable log" "$BEFORE"

# --- a rerun on the populated project ---
populated
reply 1 "$(list "$(entry use-tabs 'Use tabs')")"; reply 2 "$(list "$(entry use-tabs t)")"
job
{ [ "$RC" = 0 ] && said 'promoted use-tabs' && said 'expired stale' && [ -e "$M/sleep-use-tabs.md" ] && [ ! -e "$M/sleep-stale.md" ]; } \
  && pass "good pass on the populated project: one note promoted, the stale one expired" || fail "rerun first pass: rc=$RC [$OUT]"
BEFORE=$(project_snapshot); CALLS=$(calls); job
{ [ "$RC" = 0 ] && [ -z "$OUT" ] && [ "$CALLS" = 2 ] && [ "$(calls)" = 2 ] && [ "$(project_snapshot)" = "$BEFORE" ]; } \
  && pass "rerun adds nothing: no call, no byte changed" || fail "rerun: rc=$RC calls=$(calls) [$OUT]"

# --- what the user wrote stays byte-identical ---
fresh; project p; session one; session two; new_stub; M=$(memory_of "$P")
BOTH=$(list "$(entry use-tabs 'Use tabs')" "$(entry taken t)") # both recur; the user holds taken's file name
reply 1 "$BOTH"; reply 2 "$BOTH"
note stale; records stale "$LONG_AGO"
note stray # marked, but no record
printf '# my note\nkeep me\n' > "$M/mine.md"
printf '%s\n' '---' 'name: auto' 'description: "t"' 'metadata:' '  type: reference' '---' t > "$M/auto.md"
echo 'my own' > "$M/sleep-taken.md"
{ printf '# Index\r\n- [mine](mine.md) — mine   \n'
  printf 'w%.0s' {1..5000}
  printf '\nthe helm-sleep-job tag <!-- helm-sleep-job:stale --> marks its own lines\n'
  printf '%s\n%s\nlast' "$(tagged ghost)" "$(tagged stale)"; } > "$M/MEMORY.md"
# every note but the one the pass promotes and the one it expires
other_notes() { find "$M" -type f ! -name MEMORY.md ! -name sleep-use-tabs.md ! -name sleep-stale.md -exec shasum {} + | sort -k2; }
# the lines of MEMORY.md that do not end with a job tag
untagged() { LC_ALL=C grep -v $'<!-- helm-sleep-job:[a-z0-9-]* -->\r\\{0,1\\}$' "$M/MEMORY.md"; }
NOTES=$(other_notes); untagged > "$SCRATCH/untagged.orig"
job
{ [ "$RC" = 0 ] && said 'promoted use-tabs' && said 'expired stale' && said 'not promoted taken (file exists)' \
  && [ -e "$M/sleep-use-tabs.md" ] && [ ! -e "$M/sleep-stale.md" ] && [ -e "$M/sleep-stray.md" ] \
  && [ "$(other_notes)" = "$NOTES" ] && untagged | cmp -s "$SCRATCH/untagged.orig" - \
  && grep -qxF -- "$(tagged ghost)" "$M/MEMORY.md" && ! grep -qxF -- "$(tagged stale)" "$M/MEMORY.md"; } \
  && pass "user notes byte-identical after a promotion and an expiry, with their untagged lines" \
  || fail "user notes: rc=$RC [$OUT] $(cat -v "$M/MEMORY.md" | cut -c1-120)"

# --- hostile model text stays contained ---
fresh; project p; session one; session two; new_stub; M=$(memory_of "$P")
printf '# Index\n' > "$M/MEMORY.md"
# The same text under a path-like id and under a valid one, both seen in both sessions.
HOSTILE=$(node -e 'const text = "a\n---\ndescription: x\n---\n\u001b[31m\r\u0007\u0000 <!-- helm-sleep-job:other --> [link](http://evil.example) " + "z".repeat(5000);
  process.stdout.write(JSON.stringify({ proposals: [{ id: "use-tabs/../../x", text }, { id: "hostile", text }] }));')
reply 1 "$HOSTILE"; reply 2 "$HOSTILE"
files() { find "$SCRATCH" ! -type d ! -path "$STUB/*" ! -name '*.db-shm' ! -name '*.db-wal' | sort; }
files > "$SCRATCH/files.orig" # the list holds itself: the redirect creates it before find runs
job
NEW=$(files | comm -13 "$SCRATCH/files.orig" -)
NOTE="$M/sleep-hostile.md"
LINE=$(sed -n 2p "$M/MEMORY.md")
# bytes below 0x20 other than newline
controls() { LC_ALL=C tr -d '\012\040-\377' < "$1" | wc -c | tr -d ' '; }
{ [ "$RC" = 0 ] && said 'one: 1 proposal(s)' && said 'promoted hostile' \
  && state_is 'String(Object.keys(s.proposals)) === "hostile" && String(Object.keys(s.notes)) === "hostile"' \
  && [ "$(grep -c '^---$' "$NOTE")" = 2 ] && [ "$(grep -c '^description:' "$NOTE")" = 1 ] && [ "$(wc -l < "$NOTE" | tr -d ' ')" = 8 ] \
  && [ "$(wc -l < "$M/MEMORY.md" | tr -d ' ')" = 2 ] && [ "$(printf '%s' "$LINE" | grep -o '<!--' | grep -c .)" = 1 ] \
  && ! printf '%s' "${LINE% <!-- helm-sleep-job:hostile -->}" | grep -q '[<>]' && [ "${#LINE}" -le 200 ] \
  && [ "$(controls "$NOTE")" = 0 ] && [ "$(controls "$M/MEMORY.md")" = 0 ] \
  && [ "$NEW" = "$(printf '%s\n' "$NOTE" "$P/.claude/sleep-job/proposals.json" "$P/.claude/sleep-job/spend.json" | sort)" ]; } \
  && pass "hostile text contained: one note, one tagged line, no other file" \
  || fail "hostile: rc=$RC [$OUT] new=[$NEW] $(cat -v "$NOTE" "$M/MEMORY.md" 2>&1 | cut -c1-300)"

# --- opt-in to opt-out, end to end ---
# The shipped pieces in a fresh HOME with every default folder. Last: it moves HOME.
export HOME="$SCRATCH/e2e"
unset HELM_SUPPORT_DIR
export PROJECTS_DIR="$HOME/Documents/Projects" # for the fixtures; the job gets no such variable
ORCH="$HOME/Library/Application Support/Helm/orchestration"
SLEEP_PL="$HOME/Library/LaunchAgents/$SLEEP_LABEL.plist"
mkdir -p "${ORCH%/*}" "$PROJECTS_DIR"
cp -R "$REPO_ROOT/orchestration" "$ORCH"
project p; session one; session two; new_stub; M=$(memory_of "$P")
BOTH=$(list "$(entry use-tabs 'Use tabs')"); reply 1 "$BOTH"; reply 2 "$BOTH"
echo mine > "$M/mine.md"; printf '# Index\n- [mine](mine.md) — mine\n' > "$M/MEMORY.md"
cp "$M/mine.md" "$SCRATCH/e2e.note"; cp "$M/MEMORY.md" "$SCRATCH/e2e.index"
yours() { cmp -s "$SCRATCH/e2e.note" "$M/mine.md" && untagged | cmp -s "$SCRATCH/e2e.index" -; }

install --sleep-job
# the script is the argument after "_"
SCRIPT=$(plutil -extract ProgramArguments json -o - "$SLEEP_PL" \
  | node -e 'const a = JSON.parse(require("fs").readFileSync(0)); process.stdout.write(a[a.indexOf("_") + 1])')
{ [ "$RC" = 0 ] && [ "$SCRIPT" = "$ORCH/lib/sleep-job.sh" ] && [ -f "$SCRIPT" ] && yours; } \
  && pass "end to end: opt-in loads a plist naming the installed script" || fail "end to end opt-in: rc=$RC [$SCRIPT] $OUT"
# as launchd starts it: nothing of this shell's environment
as_launchd() { OUT=$(env -i HOME="$HOME" PATH="$JOB_BIN:/usr/bin:/bin" /bin/bash "$SCRIPT" 2>&1); RC=$?; }

as_launchd
{ [ "$RC" = 0 ] && said 'promoted use-tabs' && cmp -s "$SCRATCH/note.want" "$M/sleep-use-tabs.md" \
  && grep -qxF -- "$TABS_LINE" "$M/MEMORY.md" && yours; } \
  && pass "end to end: a run proposes, promotes one note and tags its line" || fail "end to end run: rc=$RC [$OUT]"

node -e 'const fs = require("fs"); const [file, at] = process.argv.slice(1); const s = JSON.parse(fs.readFileSync(file));
  s.proposals["use-tabs"].lastSeen = at; fs.writeFileSync(file, JSON.stringify(s));' "$P/.claude/sleep-job/proposals.json" "$OLD"
as_launchd
{ [ "$RC" = 0 ] && said 'expired use-tabs' && [ ! -e "$M/sleep-use-tabs.md" ] && ! grep -qF 'helm-sleep-job' "$M/MEMORY.md" && yours; } \
  && pass "end to end: 31 days unseen, the note and its line are gone" || fail "end to end expiry: rc=$RC [$OUT]"

install --no-sleep-job
OFF_RC=$RC
user_line UNREAD >> "$(log_of one)" # work a job that was still on would do
tree() { find "$HOME" | sort; find "$HOME" -type f -exec shasum {} + | sort; }
BEFORE=$(tree); CALLS=$(calls); as_launchd
{ [ "$OFF_RC" = 0 ] && [ ! -e "$SLEEP_PL" ] && [ "$RC" = 0 ] && [ -z "$OUT" ] && [ "$(calls)" = "$CALLS" ] \
  && [ "$(tree)" = "$BEFORE" ] && yours; } \
  && pass "end to end: after opt-out the plist is gone and a run changes nothing" || fail "end to end opt-out: rc=$OFF_RC/$RC [$OUT]"

echo "passed=$PASS_COUNT failed=$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
