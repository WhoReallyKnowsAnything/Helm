#!/bin/bash
# orchestration/install.sh
# Non-interactive, safe to re-run. Writes the 3 hook wrappers and the blocked-sweep
# LaunchAgent for the orchestration folder this script sits in, and (below) registers
# the hooks in ~/.claude/settings.json. Never touches ~/.claude/CLAUDE.md.
# --sleep-job     opt in: write and load the hourly sleep-job LaunchAgent.
# --no-sleep-job  opt out: unload that agent and delete its plist.
set -eu
shopt -u patsub_replacement 2>/dev/null || true # bash 5.2+: keep "&" literal in ${x//a/b}

ORCH_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# Hooks and launchd must run the App Support copy, never a checkout or worktree (review D-01): refuse
# any other folder before anything is written. HELM_SUPPORT_DIR places that copy for tests.
WANT_DIR="$(cd "${HELM_SUPPORT_DIR:-$HOME/Library/Application Support/Helm}/orchestration" 2>/dev/null && pwd -P)" || WANT_DIR=""
if [ "$ORCH_DIR" != "$WANT_DIR" ]; then
  echo "install.sh: refusing to run from $ORCH_DIR; run the copy in ${HELM_SUPPORT_DIR:-$HOME/Library/Application Support/Helm}/orchestration" >&2
  exit 2
fi
HOOKS_DIR="$HOME/.claude/hooks"
LOGS_DIR="$HOME/.claude/logs"
AGENTS_DIR="$HOME/Library/LaunchAgents"
PLIST_NAME="io.github.whoreallyknowsanything.helm.blocked-sweep.plist"
SLEEP_NAME="io.github.whoreallyknowsanything.helm.sleep-job.plist"
SLEEP_FLAG=""

mkdir -p "$HOOKS_DIR" "$LOGS_DIR" "$AGENTS_DIR"

# Optional Notion setup: --notion-projects-ds ID / --notion-tasks-ds ID, or the env vars
# HELM_NOTION_PROJECTS_DS_ID / HELM_NOTION_TASKS_DS_ID. Written to notion.env in the Helm
# support folder, which launch-claude.sh reads. Nothing is written when neither is given.
while [ $# -gt 0 ]; do
  case "$1" in
    --notion-projects-ds) HELM_NOTION_PROJECTS_DS_ID="${2-}"; shift ;;
    --notion-tasks-ds) HELM_NOTION_TASKS_DS_ID="${2-}"; shift ;;
    --sleep-job|--no-sleep-job)
      [ -z "$SLEEP_FLAG" ] || [ "$SLEEP_FLAG" = "$1" ] || { echo "install.sh: --sleep-job and --no-sleep-job cannot be used together" >&2; exit 2; }
      SLEEP_FLAG=$1 ;;
    *) echo "install.sh: unknown option $1" >&2; exit 2 ;;
  esac
  shift
done
NP="${HELM_NOTION_PROJECTS_DS_ID-}" NT="${HELM_NOTION_TASKS_DS_ID-}"
if [ -n "$NP$NT" ]; then
  uuid_re='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  for v in "$NP" "$NT"; do
    [[ "$v" =~ $uuid_re ]] || { echo "install.sh: both Notion data source IDs must be UUIDs (lowercase, dashed): '$v'" >&2; exit 2; }
  done
  NOTION_DIR="${HELM_SUPPORT_DIR:-$HOME/Library/Application Support/Helm}"
  mkdir -p "$NOTION_DIR"
  printf 'HELM_NOTION_PROJECTS_DS_ID=%s\nHELM_NOTION_TASKS_DS_ID=%s\n' "$NP" "$NT" > "$NOTION_DIR/notion.env"
  chmod 600 "$NOTION_DIR/notion.env"
  echo "wrote $NOTION_DIR/notion.env"
fi

# $1 = template, $2 = output, $3 = mode, $4 = escaped orch dir, $5 = escaped home
render() {
  local body tmp
  body=$(cat "$1")
  body=${body//@ORCH_DIR@/$4}
  body=${body//@HOME@/$5}
  tmp=$(mktemp "$2.XXXXXX")
  printf '%s\n' "$body" > "$tmp"
  chmod "$3" "$tmp"
  mv -f "$tmp" "$2"
  echo "wrote $2"
}

# Wrappers hold the path inside double quotes: escape \ " $ and backtick.
sh_esc() { local v=$1; v=${v//\\/\\\\}; v=${v//\"/\\\"}; v=${v//\$/\\\$}; printf '%s' "${v//\`/\\\`}"; }
# The plist is XML: escape & < >.
xml_esc() { local v=$1; v=${v//&/&amp;}; v=${v//</&lt;}; printf '%s' "${v//>/&gt;}"; }

for w in git-gate permission-hold worker-cap; do
  render "$ORCH_DIR/templates/$w-wrapper.sh.in" "$HOOKS_DIR/$w-wrapper.sh" 755 "$(sh_esc "$ORCH_DIR")" ""
done

OLD_LABEL_PREFIX="com.claude-multi-session-orchestrator"
for j in blocked-sweep; do
  old="$OLD_LABEL_PREFIX.$j"
  if [ -f "$AGENTS_DIR/$old.plist" ] || launchctl print "gui/$(id -u)/$old" >/dev/null 2>&1; then
    launchctl bootout "gui/$(id -u)/$old" 2>/dev/null || true
    rm -f "$AGENTS_DIR/$old.plist"
  fi
done

# The prompt-cache ping job was removed (orchestration review D-08). A machine that installed it keeps
# the job until this runs once; the label is named here only because it cannot be removed unnamed.
GONE="io.github.whoreallyknowsanything.helm.cache-ping"
if [ -f "$AGENTS_DIR/$GONE.plist" ] || launchctl print "gui/$(id -u)/$GONE" >/dev/null 2>&1; then
  launchctl bootout "gui/$(id -u)/$GONE" 2>/dev/null || true
  rm -f "$AGENTS_DIR/$GONE.plist"
fi

PLIST="$AGENTS_DIR/$PLIST_NAME"
render "$ORCH_DIR/launchd/$PLIST_NAME" "$PLIST" 644 "$(xml_esc "$ORCH_DIR")" "$(xml_esc "$HOME")"
plutil -lint "$PLIST" >/dev/null
launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null || true # "not loaded" is fine
launchctl bootstrap "gui/$(id -u)" "$PLIST"

# The sleep job is opt-in: its plist is the on/off switch, and a run with neither flag leaves it alone.
SLEEP_PLIST="$AGENTS_DIR/$SLEEP_NAME"
if [ "$SLEEP_FLAG" = --sleep-job ]; then
  render "$ORCH_DIR/launchd/$SLEEP_NAME" "$SLEEP_PLIST" 644 "$(xml_esc "$ORCH_DIR")" "$(xml_esc "$HOME")"
  plutil -lint "$SLEEP_PLIST" >/dev/null
  launchctl bootout "gui/$(id -u)" "$SLEEP_PLIST" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$SLEEP_PLIST"
elif [ "$SLEEP_FLAG" = --no-sleep-job ] && [ -f "$SLEEP_PLIST" ]; then
  launchctl bootout "gui/$(id -u)" "$SLEEP_PLIST" 2>/dev/null || true
  rm -f "$SLEEP_PLIST"
fi

# --- hooks in ~/.claude/settings.json ---
command -v node >/dev/null || { echo "install.sh: node is required to edit settings.json but was not found on PATH" >&2; exit 1; }
node - "$HOME/.claude/settings.json" "$ORCH_DIR" "$HOOKS_DIR" "$(command -v lean-ctx || true)" <<'JS'
const fs = require("fs");
const [file, orch, hooksDir, leanCtx] = process.argv.slice(2);
const die = (m) => { console.error("install.sh: " + m); process.exit(1); };

let raw = null, s = {};
if (fs.existsSync(file)) {
  raw = fs.readFileSync(file, "utf8");
  try { s = JSON.parse(raw); } catch (e) { die(file + " is not valid JSON, left unchanged: " + e.message); }
}
if (s === null || typeof s !== "object" || Array.isArray(s)) die(file + " is not a JSON object, left unchanged");
if (s.hooks === undefined) s.hooks = {};
if (s.hooks === null || typeof s.hooks !== "object" || Array.isArray(s.hooks)) die(file + ': "hooks" is not an object, left unchanged');

// The command path holds a space (the runtime folder), so every path is quoted.
const relay = { type: "command", command: `"${orch}/hooks/worker-relay.sh"`, timeout: 15 };
const wrap = (n) => ({ type: "command", command: `bash "${hooksDir}/${n}-wrapper.sh"`, timeout: 900, onFailure: "block" });
// The cost-cap hook runs on every tool call and prompt of every session: no onFailure, so one bug in it
// cannot lock them all out. Its wrapper already denies a worker's call when the script is missing.
const capWrap = { type: "command", command: `bash "${hooksDir}/worker-cap-wrapper.sh"`, timeout: 900 };
// The git gate goes on native Bash. Skip it when settings.json or settings.local.json already gates a
// matcher that covers Bash, e.g. "Bash|bash".
// An mcp__lean-ctx__ctx_shell gate from an earlier install is never touched: while lean-ctx is installed
// it is that tool's only push gate. Remove it by hand once lean-ctx is uninstalled and every session
// that loaded it has ended.
const readJson = (f) => { try { return JSON.parse(fs.readFileSync(f, "utf8")); } catch { return null; } };
const localFile = require("path").join(require("path").dirname(file), "settings.local.json");
const gates = (o, tool) => !!o && !!o.hooks && Array.isArray(o.hooks.PreToolUse) && o.hooks.PreToolUse.some((g) =>
  g && typeof g.matcher === "string" && g.matcher.split("|").includes(tool) && Array.isArray(g.hooks) &&
  g.hooks.some((h) => h && typeof h.command === "string" && /git-gate-wrapper\.sh|git-approval-gate\.sh/.test(h.command)));
const local = readJson(localFile);
const gated = (tool) => gates(s, tool) || gates(local, tool);
if (leanCtx && !gated("mcp__lean-ctx__ctx_shell"))
  console.error("install.sh: warning: lean-ctx is installed and no git gate covers mcp__lean-ctx__ctx_shell; a push through it is not held");
const wanted = [
  ["PermissionRequest", undefined, wrap("permission-hold"), "permission-hold-wrapper.sh"],
  ...(gated("Bash") ? [] : [["PreToolUse", "Bash", wrap("git-gate"), "git-gate-wrapper.sh"]]),
  ["PostToolUse", "Bash|WebFetch|mcp__.*|Write|Edit|MultiEdit|NotebookEdit", relay, "worker-relay.sh"],
  ["PostToolUseFailure", "Bash", relay, "worker-relay.sh"],
  ["PreToolUse", undefined, relay, "worker-relay.sh"],
  ["SessionStart", undefined, relay, "worker-relay.sh"],
  ["Stop", undefined, relay, "worker-relay.sh"],
  ["UserPromptSubmit", undefined, relay, "worker-relay.sh"],
  ["PreToolUse", undefined, capWrap, "worker-cap-wrapper.sh"],
  ["UserPromptSubmit", undefined, capWrap, "worker-cap-wrapper.sh"],
];
const isManaged = (h, name) => h && typeof h.command === "string" && h.command.includes(name);

// The typed-command gate is removed: an earlier install's two entries point at a script that is gone.
for (const [ev, matcher] of [["UserPromptSubmit", undefined], ["PreToolUse", "Skill"]]) {
  if (!Array.isArray(s.hooks[ev])) continue;
  s.hooks[ev] = s.hooks[ev].filter((g) => {
    if (!g || g.matcher !== matcher || !Array.isArray(g.hooks)) return true;
    const kept = g.hooks.filter((h) => !isManaged(h, "/orchestration/hooks/typed-command-gate.sh"));
    const emptied = g.hooks.length > 0 && kept.length === 0;
    g.hooks = kept;
    return !emptied;
  });
}

for (const [ev, matcher, hook, name] of wanted) {
  if (s.hooks[ev] === undefined) s.hooks[ev] = [];
  if (!Array.isArray(s.hooks[ev])) die(`hooks.${ev} is not an array, left unchanged`);
  const groups = s.hooks[ev];
  let placed = false;
  for (const g of groups) {
    if (!g || !Array.isArray(g.hooks)) continue;
    // A relay on PreToolUse and one on PostToolUse differ by matcher, so match the group's matcher too.
    if (g.matcher !== matcher) continue;
    g.hooks = g.hooks.flatMap((h) => {
      if (!isManaged(h, name)) return [h];
      if (placed) return [];
      placed = true;
      return [{ ...h, ...hook }];
    });
  }
  if (!placed) groups.push({ ...(matcher === undefined ? {} : { matcher }), hooks: [{ ...hook }] });
  s.hooks[ev] = groups.filter((g) => !(g && Array.isArray(g.hooks) && g.hooks.length === 0));
}

const out = JSON.stringify(s, null, 2) + "\n";
if (out === raw) { console.log("unchanged " + file); process.exit(0); }
fs.mkdirSync(require("path").dirname(file), { recursive: true });
const bak = file + ".bak-before-install";
if (raw !== null && !fs.existsSync(bak)) fs.writeFileSync(bak, raw);
const tmp = file + ".tmp-" + process.pid;
fs.writeFileSync(tmp, out);
fs.renameSync(tmp, file);
console.log("wrote " + file);
JS
