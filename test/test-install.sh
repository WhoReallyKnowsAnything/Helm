#!/bin/bash
# test/test-install.sh
# Runs orchestration/install.sh against a scratch HOME with a stub launchctl on PATH.
# The orchestration folder is copied to a path with a space, so quoting is exercised.
# Plain bash, no framework. Never touches the real ~/.claude or ~/Library.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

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

export HELM_SUPPORT_DIR="$SCRATCH/Helm Support" # the folder install.sh accepts; other homes below use it too
ORCH="$SCRATCH/Helm Support/orchestration"
cp -R "$REPO_ROOT/orchestration" "$ORCH"
# A copy of the real file, so a test that deletes the duplicate check edits only this one.
INSTALL="${INSTALL_SH:-$ORCH/install.sh}"

LOG="$SCRATCH/launchctl.log"
printf '#!/bin/bash\n[ "$1" = print ] && exit 1\necho "$@" >> "%s"\n' "$LOG" > "$SCRATCH/bin/launchctl"
chmod +x "$SCRATCH/bin/launchctl"
export PATH="$SCRATCH/bin:$PATH"

S="$HOME/.claude/settings.json"
W1="$HOME/.claude/hooks/git-gate-wrapper.sh"
W2="$HOME/.claude/hooks/permission-hold-wrapper.sh"
W3="$HOME/.claude/hooks/worker-cap-wrapper.sh"
PL="$HOME/Library/LaunchAgents/io.github.whoreallyknowsanything.helm.blocked-sweep.plist"
hashes() { shasum "$W1" "$W2" "$W3" "$PL" 2>/dev/null; }

echo "test-install"

# CLAUDE.md sentinel and a settings file with unrelated content and an old-root relay entry
mkdir -p "$HOME/.claude"
echo "my rules" > "$HOME/.claude/CLAUDE.md"
CLAUDE_SUM=$(shasum "$HOME/.claude/CLAUDE.md")
cat > "$S" <<'EOF'
{
  "model": "keep-me",
  "hooks": {
    "PreToolUse": [
      {"matcher": "Bash", "hooks": [{"type": "command", "command": "echo unrelated", "timeout": 5}]},
      {"hooks": [{"type": "command", "command": "/old/root/orchestration/hooks/worker-relay.sh", "timeout": 15}]},
      {"matcher": "Skill", "hooks": [{"type": "command", "command": "/old/root/orchestration/hooks/typed-command-gate.sh", "timeout": 90}, {"type": "command", "command": "echo other-skill"}, {"type": "command", "command": "bash ~/bin/my-typed-command-gate.sh"}]}
    ],
    "UserPromptSubmit": [
      {"hooks": [{"type": "command", "command": "/old/root/orchestration/hooks/typed-command-gate.sh", "timeout": 90}]}
    ],
    "Notification": [{"hooks": [{"type": "command", "command": "echo note"}]}]
  }
}
EOF
cp "$S" "$SCRATCH/settings.orig.json"

bash "$INSTALL" >"$SCRATCH/run1.out" 2>&1; rc=$?
[ "$rc" -eq 0 ] && pass "first run exits 0" || { fail "first run exit $rc: $(cat "$SCRATCH/run1.out")"; }

# --- wrappers and plist ---
for w in "$W1" "$W2" "$W3"; do
  [ -x "$w" ] && pass "$(basename "$w") is executable" || fail "$(basename "$w") missing or not executable"
  grep -qF "$ORCH/hooks/" "$w" && pass "$(basename "$w") holds the scratch orchestration path" || fail "$(basename "$w") lacks the scratch path"
  grep -q "/Users/\|@ORCH_DIR@" "$w" && fail "$(basename "$w") holds an owner path or a token" || pass "$(basename "$w") holds no owner path or token"
done
plutil -lint "$PL" >/dev/null 2>&1 && pass "plist passes plutil -lint" || fail "plist fails plutil -lint"
{ grep -qF "$ORCH/lib/dispatch-task.sh" "$PL" && grep -qF "$HOME/.claude/logs/approval-sweep-launchd.log" "$PL" \
  && ! grep -q "/Users/\|@ORCH_DIR@\|@HOME@" "$PL"; } && pass "plist holds the scratch paths only" || fail "plist paths wrong"

# --- re-run changes nothing ---
H1=$(hashes); S1=$(shasum "$S")
bash "$INSTALL" >/dev/null 2>&1
[ "$(hashes)" = "$H1" ] && pass "second run leaves wrappers and plist byte-identical" || fail "second run changed wrappers or plist"
[ "$(shasum "$S")" = "$S1" ] && pass "second run leaves settings byte-identical" || fail "second run changed settings"
LINES=$(grep -c . "$LOG")
# Each run: bootout+bootstrap of the blocked-sweep plist and nothing else.
{ [ "$LINES" -eq 4 ] \
  && sed -n '1p;3p' "$LOG" | grep -q "^bootout gui/[0-9]* $PL\$" && sed -n '2p;4p' "$LOG" | grep -q "^bootstrap gui/[0-9]* $PL\$"; } \
  && pass "launchctl got bootout then bootstrap with the plist path" || fail "launchctl log wrong: $(cat "$LOG")"
# The cache-ping job is gone (review D-08); this test names its label only to prove it is not installed.
CPLABEL="io.github.whoreallyknowsanything.helm.cache-ping"
CPPL="$HOME/Library/LaunchAgents/$CPLABEL.plist"
[ ! -e "$CPPL" ] && ! grep -q "$CPLABEL" "$LOG" && pass "a fresh run installs no cache-ping plist and makes no cache-ping call" || fail "cache-ping installed or called on a fresh run"
# The sleep job is opt-in (D-10); its opt-in and opt-out are tested in test-sleep-job.sh.
[ ! -e "$HOME/Library/LaunchAgents/io.github.whoreallyknowsanything.helm.sleep-job.plist" ] \
  && pass "a default run installs no sleep plist" || fail "sleep plist installed by a default run"
grep -q 'sleep-job' "$LOG" && fail "a default run made a sleep-job launchctl call" || pass "a default run makes no sleep-job launchctl call"

# --- settings content ---
cat > "$SCRATCH/check.js" <<'EOF'
const fs = require("fs"), assert = require("assert");
const [file, origFile, orch] = process.argv.slice(2);
const s = JSON.parse(fs.readFileSync(file, "utf8")), o = JSON.parse(fs.readFileSync(origFile, "utf8"));
assert.strictEqual(s.model, o.model);
assert.deepStrictEqual(s.hooks.Notification, o.hooks.Notification);
assert.deepStrictEqual(s.hooks.PreToolUse[0], o.hooks.PreToolUse[0]);
const count = (ev, name) => (s.hooks[ev] || []).flatMap((g) => g.hooks).filter((h) => h.command.includes(name)).length;
for (const ev of ["PostToolUse", "PostToolUseFailure", "PreToolUse", "SessionStart", "Stop", "UserPromptSubmit"]) assert.strictEqual(count(ev, "worker-relay.sh"), 1, ev);
assert.strictEqual(count("PermissionRequest", "permission-hold-wrapper.sh"), 1);
// one entry, on native Bash
assert.strictEqual(count("PreToolUse", "git-gate-wrapper.sh"), 1);
assert.deepStrictEqual(s.hooks.PreToolUse.filter((g) => g.hooks.some((h) => h.command.includes("git-gate-wrapper.sh"))).map((g) => g.matcher), ["Bash"]);
// the removed typed-command gate: both old entries deleted, the other hooks in its Skill group kept, a foreign one of a like name too
assert(!JSON.stringify(s).includes("/orchestration/hooks/typed-command-gate.sh"), "typed-command gate entry left");
assert.deepStrictEqual(s.hooks.PreToolUse.filter((g) => g.matcher === "Skill"), [{ matcher: "Skill", hooks: [{ type: "command", command: "echo other-skill" }, { type: "command", command: "bash ~/bin/my-typed-command-gate.sh" }] }]);
const all = JSON.stringify(s);
assert(!all.includes("/old/root"), "old root still present");
assert(all.includes(orch), "scratch root missing");
const pre = s.hooks.PermissionRequest[0].hooks[0];
assert.strictEqual(pre.onFailure, "block");
EOF
node "$SCRATCH/check.js" "$S" "$SCRATCH/settings.orig.json" "$ORCH" 2>"$SCRATCH/check.err" \
  && pass "unrelated entries equal, each managed event has 1 entry on the scratch root, old root moved" \
  || fail "settings check: $(cat "$SCRATCH/check.err")"
# worker-cap: its own wrapper entry on PreToolUse and UserPromptSubmit, timeout 900, no onFailure key;
# the other managed counts above are unchanged and still checked, and the first PreToolUse group is byte for byte.
cat > "$SCRATCH/capcheck.js" <<'EOF'
const fs = require("fs"), assert = require("assert");
const s = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
for (const ev of ["PreToolUse", "UserPromptSubmit"]) {
  const hs = (s.hooks[ev] || []).flatMap((g) => g.hooks).filter((h) => h.command.includes("worker-cap-wrapper.sh"));
  assert.strictEqual(hs.length, 1, ev);
  assert.strictEqual(hs[0].timeout, 900, ev);
  assert.ok(!("onFailure" in hs[0]), ev + " has onFailure");
  assert.ok((s.hooks[ev] || []).some((g) => g.matcher === undefined && g.hooks.length === 1 && g.hooks[0].command.includes("worker-cap-wrapper.sh")), ev + " not its own entry");
}
for (const ev of ["PostToolUse", "SessionStart", "Stop"]) assert.ok(!JSON.stringify(s.hooks[ev]).includes("worker-cap"), ev);
EOF
node "$SCRATCH/capcheck.js" "$S" 2>"$SCRATCH/capcheck.err" \
  && pass "worker-cap: one wrapper entry on PreToolUse and on UserPromptSubmit, timeout 900, no onFailure key" \
  || fail "worker-cap registration: $(cat "$SCRATCH/capcheck.err")"
[ -f "$S.bak-before-install" ] && cmp -s "$S.bak-before-install" "$SCRATCH/settings.orig.json" && pass "backup holds the original file" || fail "backup missing or wrong"

# --- registered command strings run with a space in the root ---
CMD=$(jq -r '.hooks.SessionStart[0].hooks[0].command' "$S")
OUT=$(bash -c "$CMD" </dev/null 2>&1)
case "$OUT" in *"No such file"*) fail "registered relay command fails on the spaced root: $OUT";; *) pass "registered relay command finds its script on a spaced root";; esac

# --- CLAUDE.md untouched ---
[ "$(shasum "$HOME/.claude/CLAUDE.md")" = "$CLAUDE_SUM" ] && pass "CLAUDE.md untouched" || fail "CLAUDE.md changed"

# --- old-label migration ---
OLDPL="$HOME/Library/LaunchAgents/com.claude-multi-session-orchestrator.blocked-sweep.plist"
: > "$LOG"
echo old > "$OLDPL"
bash "$INSTALL" >/dev/null 2>&1
{ [ ! -e "$OLDPL" ] && grep -q "^bootout gui/[0-9]*/com.claude-multi-session-orchestrator.blocked-sweep\$" "$LOG" \
  && [ "$(grep -n 'orchestrator.blocked-sweep' "$LOG" | head -1 | cut -d: -f1)" -lt "$(grep -n '^bootstrap' "$LOG" | head -1 | cut -d: -f1)" ]; } \
  && pass "old-label plist booted out and removed before the new load" || fail "old-label migration wrong: $(cat "$LOG")"
: > "$LOG"
bash "$INSTALL" >/dev/null 2>&1
grep -q "claude-multi-session-orchestrator" "$LOG" && fail "migration not silent when the old label is absent" || pass "no old-label calls when the old label is absent"

# --- leftover cache-ping job: booted out and removed once, never bootstrapped ---
: > "$LOG"
echo leftover > "$CPPL"
bash "$INSTALL" >/dev/null 2>&1
{ [ ! -e "$CPPL" ] && grep -q "^bootout gui/[0-9]*/$CPLABEL\$" "$LOG" && ! grep -q "^bootstrap .*$CPLABEL" "$LOG"; } \
  && pass "leftover cache-ping plist booted out and removed, not bootstrapped" || fail "cache-ping removal wrong: $(cat "$LOG")"

# --- only the App Support copy may install ---
RH="$SCRATCH/refuse"; mkdir -p "$RH/.claude"
cp -R "$REPO_ROOT/orchestration" "$SCRATCH/elsewhere"
echo '{"model":"untouched"}' > "$RH/.claude/settings.json"
RS=$(shasum "$RH/.claude/settings.json")
env -u HELM_SUPPORT_DIR HOME="$RH" bash "$SCRATCH/elsewhere/install.sh" >"$SCRATCH/refuse.out" 2>&1; rc=$?
{ [ "$rc" -ne 0 ] && [ "$(shasum "$RH/.claude/settings.json")" = "$RS" ] && [ ! -e "$RH/.claude/hooks" ] && [ ! -e "$RH/Library" ] \
  && grep -qF "$SCRATCH/elsewhere" "$SCRATCH/refuse.out"; } \
  && pass "install.sh from another folder: exit $rc, nothing written, settings unchanged" || fail "install.sh ran from another folder (exit $rc): $(cat "$SCRATCH/refuse.out")"

AH="$SCRATCH/appsupport"; AO="$AH/Library/Application Support/Helm/orchestration"; mkdir -p "$AH/.claude" "$(dirname "$AO")"
cp -R "$REPO_ROOT/orchestration" "$AO"
env -u HELM_SUPPORT_DIR HOME="$AH" bash "$AO/install.sh" >"$SCRATCH/as.out" 2>&1; rc=$?
{ [ "$rc" -eq 0 ] && grep -qF "$AO/hooks/" "$AH/.claude/hooks/git-gate-wrapper.sh" && grep -qF "$AO/hooks/" "$AH/.claude/hooks/permission-hold-wrapper.sh" \
  && grep -qF "$AO/lib/dispatch-task.sh" "$AH/Library/LaunchAgents/io.github.whoreallyknowsanything.helm.blocked-sweep.plist"; } \
  && pass "App Support copy with no override installs, wrappers and plist hold its path" || fail "App Support run (exit $rc): $(cat "$SCRATCH/as.out")"

# --- malformed settings ---
echo '{ not json' > "$S"
BAD=$(shasum "$S")
bash "$INSTALL" >"$SCRATCH/bad.out" 2>&1; rc=$?
{ [ "$rc" -ne 0 ] && [ "$(shasum "$S")" = "$BAD" ]; } && pass "malformed settings: exit $rc, file unchanged" || fail "malformed settings: exit $rc or file changed"

# --- native Bash git gate ---
cat > "$SCRATCH/gates.js" <<'EOF'
// Prints "<n>" git-gate entries on matchers that match native Bash, over the given settings files.
const fs = require("fs");
let n = 0;
for (const f of process.argv.slice(2)) {
  if (!fs.existsSync(f)) continue;
  const s = JSON.parse(fs.readFileSync(f, "utf8"));
  for (const g of (s.hooks && s.hooks.PreToolUse) || [])
    if (typeof g.matcher === "string" && g.matcher.split("|").includes("Bash"))
      n += (g.hooks || []).filter((h) => /git-gate-wrapper\.sh|git-approval-gate\.sh/.test(h.command)).length;
}
console.log(n);
EOF
bashgates() { node "$SCRATCH/gates.js" "$@"; }

# fresh home: nothing but the installer's own files
FH="$SCRATCH/fresh"; mkdir -p "$FH"
HOME="$FH" bash "$INSTALL" >/dev/null 2>&1
[ "$(bashgates "$FH/.claude/settings.json")" = 1 ] && pass "fresh home: one native Bash git-gate entry" || fail "fresh home: Bash git-gate entries = $(bashgates "$FH/.claude/settings.json")"
HOME="$FH" bash "$INSTALL" >/dev/null 2>&1
[ "$(bashgates "$FH/.claude/settings.json")" = 1 ] && pass "fresh home: re-run adds no second Bash entry" || fail "fresh home re-run: entries = $(bashgates "$FH/.claude/settings.json")"

# owner-shaped home: the Bash|bash git gate sits in settings.local.json, other hooks around it
OH="$SCRATCH/owner"; mkdir -p "$OH/.claude"
cat > "$OH/.claude/settings.local.json" <<EOF
{
  "hooks": {
    "PreToolUse": [
      {"matcher": "Bash|bash", "hooks": [
        {"type": "command", "command": "bash ~/.claude/hooks/enforce-ctx-shell.sh"},
        {"type": "command", "command": "bash ~/.claude/hooks/git-gate-wrapper.sh", "timeout": 900, "onFailure": "block"},
        {"type": "command", "command": "bash ~/.claude/hooks/blocks-raw-file-read.sh"}]},
      {"matcher": "Read", "hooks": [{"type": "command", "command": "echo r"}]}
    ]
  }
}
EOF
cat > "$OH/.claude/settings.json" <<'EOF'
{"hooks": {"PreToolUse": [
  {"matcher": "mcp__lean-ctx__ctx_shell", "hooks": [{"type": "command", "command": "echo mine"}]},
  {"matcher": "Bash", "hooks": [{"type": "command", "command": "echo bash-mine"}]}
]}}
EOF
LOC_SUM=$(shasum "$OH/.claude/settings.local.json"); cp "$OH/.claude/settings.json" "$SCRATCH/owner-settings.orig.json"
HOME="$OH" bash "$INSTALL" >/dev/null 2>&1
[ "$(shasum "$OH/.claude/settings.local.json")" = "$LOC_SUM" ] && pass "owner home: settings.local.json untouched" || fail "owner home: settings.local.json changed"
[ "$(bashgates "$OH/.claude/settings.json" "$OH/.claude/settings.local.json")" = 1 ] \
  && pass "owner home: still one Bash git-gate entry across both files" || fail "owner home: Bash git-gate entries = $(bashgates "$OH/.claude/settings.json" "$OH/.claude/settings.local.json")"
node -e '
const a=require("assert"),fs=require("fs");
const s=JSON.parse(fs.readFileSync(process.argv[1])),o=JSON.parse(fs.readFileSync(process.argv[2]));
a.deepStrictEqual(s.hooks.PreToolUse.slice(0,2),o.hooks.PreToolUse);
' "$OH/.claude/settings.json" "$SCRATCH/owner-settings.orig.json" 2>"$SCRATCH/own.err" \
  && pass "owner home: existing hooks kept, same order" || fail "owner home: hooks changed: $(cat "$SCRATCH/own.err")"

# an existing Bash|bash git gate in settings.json itself is left as it is
BH="$SCRATCH/bashbar"; mkdir -p "$BH/.claude"
echo '{"hooks":{"PreToolUse":[{"matcher":"Bash|bash","hooks":[{"type":"command","command":"bash ~/.claude/hooks/git-gate-wrapper.sh"}]}]}}' > "$BH/.claude/settings.json"
HOME="$BH" bash "$INSTALL" >/dev/null 2>&1
[ "$(bashgates "$BH/.claude/settings.json")" = 1 ] && pass "Bash|bash entry in settings.json: no second entry" || fail "Bash|bash in settings.json: entries = $(bashgates "$BH/.claude/settings.json")"

# an existing ctx_shell gate stays while lean-ctx is installed, and still holds a push
printf '#!/bin/bash\nexit 0\n' > "$SCRATCH/bin/lean-ctx"; chmod +x "$SCRATCH/bin/lean-ctx"
CH="$SCRATCH/ctxhome"; mkdir -p "$CH/.claude"
CTX_GROUP='{"matcher":"mcp__lean-ctx__ctx_shell","hooks":[{"type":"command","command":"bash \"$HOME/.claude/hooks/git-gate-wrapper.sh\"","timeout":900,"onFailure":"block"}]}'
printf '{"hooks":{"PreToolUse":[%s]}}\n' "$CTX_GROUP" > "$CH/.claude/settings.json"
HOME="$CH" bash "$INSTALL" >/dev/null 2>"$SCRATCH/ctx.err"
node -e '
const a=require("assert"),fs=require("fs");
const s=JSON.parse(fs.readFileSync(process.argv[1]));
a.deepStrictEqual(s.hooks.PreToolUse[0],JSON.parse(process.argv[2]));
' "$CH/.claude/settings.json" "$CTX_GROUP" 2>"$SCRATCH/own.err" \
  && pass "ctx_shell home: the existing ctx_shell gate entry is kept as it was" || fail "ctx_shell home: $(cat "$SCRATCH/own.err")"
[ "$(bashgates "$CH/.claude/settings.json")" = 1 ] && pass "ctx_shell home: a native Bash gate is added beside it" || fail "ctx_shell home: Bash entries = $(bashgates "$CH/.claude/settings.json")"
grep -q 'warning: lean-ctx' "$SCRATCH/ctx.err" && fail "ctx_shell home: warned although ctx_shell is gated" || pass "ctx_shell home: no warning"
O=$(printf '{"tool_name":"mcp__lean-ctx__ctx_shell","tool_use_id":"toolu_c","cwd":"/tmp","tool_input":{"command":"rtk git push"}}' | HOME="$CH" bash "$CH/.claude/hooks/git-gate-wrapper.sh" 2>/dev/null)
case "$O" in *'"permissionDecision":"ask"'*) pass "ctx_shell home: rtk git push through ctx_shell is held";; *) fail "ctx_shell home: rtk git push got [$O]";; esac
LH="$SCRATCH/leanfresh"; mkdir -p "$LH"
HOME="$LH" bash "$INSTALL" >/dev/null 2>"$SCRATCH/lean.err"
grep -q ctx_shell "$LH/.claude/settings.json" && fail "fresh home with lean-ctx: a ctx_shell entry was added" || pass "fresh home: no ctx_shell entry is added"
grep -q 'warning: lean-ctx' "$SCRATCH/lean.err" && pass "fresh home with lean-ctx: warns that ctx_shell is ungated" || fail "fresh home with lean-ctx: no warning"
rm -f "$SCRATCH/bin/lean-ctx"

# the installed wrapper on a native Bash payload: silent for non-git, ask for git, never allow
GP() { node -e 'process.stdout.write(JSON.stringify({tool_name:"Bash",tool_use_id:"toolu_i",cwd:"/tmp",tool_input:{command:process.argv[1]}}))' "$1" | HOME="$FH" bash "$FH/.claude/hooks/git-gate-wrapper.sh" 2>/dev/null; }
[ -z "$(GP 'ls -la')" ] && pass "gate wrapper: non-git Bash command gets no output" || fail "gate wrapper: output for ls: $(GP 'ls -la')"
for c in 'git push origin main' 'rtk git push' 'gh pr create --title x'; do
  O=$(GP "$c")
  case "$O" in *'"allow"'*) fail "gate wrapper: '$c' got allow";; *'"permissionDecision":"ask"'*) pass "gate wrapper: '$c' gets ask";; *) fail "gate wrapper: '$c' got [$O]";; esac
done

# --- the worker-cap wrapper: missing script denies a worker's call, passes everyone else; present passes through ---
CW_HOOK="$ORCH/hooks/worker-cap.sh"; CW_SAVE="$SCRATCH/worker-cap.sh.saved"
CWW="$FH/.claude/hooks/worker-cap-wrapper.sh"
CWP() { # event cwd
  node -e 'process.stdout.write(JSON.stringify({session_id:"s",cwd:process.argv[2],hook_event_name:process.argv[1],tool_name:"Bash",tool_input:{command:"ls"}}))' "$1" "$2" | HOME="$FH" PATH="/usr/bin:/bin" bash "$CWW" 2>/dev/null
}
mv "$CW_HOOK" "$CW_SAVE"
O=$(CWP PreToolUse /x/.claude/worktrees/w); R=$?
{ [ "$R" = 0 ] && printf '%s' "$O" | jq -e '.hookSpecificOutput.hookEventName == "PreToolUse" and .hookSpecificOutput.permissionDecision == "deny" and (.hookSpecificOutput.permissionDecisionReason | contains("worker-cap.sh"))' >/dev/null; } \
  && pass "worker-cap wrapper: script missing, a worktree PreToolUse is denied naming the script (no node on PATH)" || fail "worker-cap wrapper PreToolUse: [$O]"
O=$(CWP UserPromptSubmit /x/.claude/worktrees/w)
printf '%s' "$O" | jq -e '.decision == "block" and (.reason | contains("worker-cap.sh"))' >/dev/null \
  && pass "worker-cap wrapper: script missing, a worktree UserPromptSubmit is blocked naming the script" || fail "worker-cap wrapper UserPromptSubmit: [$O]"
O=$(CWP PreToolUse /tmp/elsewhere); R=$?
{ [ -z "$O" ] && [ "$R" = 0 ]; } && pass "worker-cap wrapper: script missing, any other cwd prints nothing and exits 0" || fail "worker-cap wrapper other cwd: [$O]"
printf '#!/bin/bash\ncat\nprintf STUB-RAN\n' > "$CW_HOOK"; chmod 755 "$CW_HOOK"
O=$(CWP PreToolUse /x/.claude/worktrees/w)
case "$O" in *'"cwd":"/x/.claude/worktrees/w"'*STUB-RAN) pass "worker-cap wrapper: script present, payload and output pass through untouched" ;; *) fail "worker-cap wrapper pass-through: [$O]" ;; esac
mv -f "$CW_SAVE" "$CW_HOOK"

# --- the permission-hold wrapper runs its script from a path with a space ($ORCH is under "Helm Support") ---
# session-state.sh is moved aside: the wrapper then treats any worktree cwd as a worker, with no state store.
PH_HOOK="$ORCH/hooks/permission-hold.sh"; PH_SAVE="$SCRATCH/permission-hold.sh.saved"
PH_LIB="$ORCH/lib/session-state.sh"
PHW="$FH/.claude/hooks/permission-hold-wrapper.sh"
PH() { printf '{"cwd":"/x/.claude/worktrees/w","tool_name":"Bash"}' | HOME="$FH" APPROVAL_HOOK_ALARM_SECS=3 bash "$PHW" 2>/dev/null; }
mv "$PH_HOOK" "$PH_SAVE"; mv "$PH_LIB" "$PH_SAVE.lib"
ALLOW='{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}'
printf '#!/bin/bash\nprintf %%s '\''%s'\''\n' "$ALLOW" > "$PH_HOOK"; chmod 755 "$PH_HOOK"
O=$(PH)
[ "$O" = "$ALLOW" ] && pass "permission-hold wrapper: script under a path with a space runs" || fail "permission-hold wrapper path with space: [$O]"
printf '#!/bin/bash\nexec sleep 30\n' > "$PH_HOOK"
O=$(PH)
case "$O" in *'"behavior":"deny"'*'timed out'*) pass "permission-hold wrapper: its own alarm ends in a deny" ;; *) fail "permission-hold wrapper alarm: [$O]" ;; esac
mv -f "$PH_SAVE" "$PH_HOOK"; mv -f "$PH_SAVE.lib" "$PH_LIB"

echo "passed=$PASS_COUNT failed=$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
