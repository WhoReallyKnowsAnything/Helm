#!/bin/bash
# test/code-mode-uat.sh
# Sets up the Helm checks the user performs on a worker dispatched with no option, so in
# Code Mode by default (phase 1, plan 2, task 4; phase 2, plan 4, task 2). The user runs both steps from a terminal:
#   bash test/code-mode-uat.sh setup <new folder>     scratch project with a local bare remote
#   bash test/code-mode-uat.sh dispatch <folder>      after opening <folder> in Helm
# Never touches gate holds and never answers anything.

set -eu
LABEL="code-mode-uat"
ASKED='WebFetch(domain:example.com)' # an ask rule prompts even in auto mode; the user's hooks do not redirect WebFetch
usage() { echo "usage: bash $0 setup <new folder> | dispatch <folder>" >&2; exit 2; }
[ $# -eq 2 ] && [ -n "$2" ] || usage
command -v git >/dev/null && command -v jq >/dev/null || { echo "Error: git and jq are required" >&2; exit 1; }
SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
REPO_DIR="$(dirname "$(dirname "$SCRIPT")")"

# Absolute, symlink-resolved path: the gate hook sees the real one.
abs() { local d; d="$(cd "$(dirname "$1")" && pwd -P)" || return 1; printf '%s/%s' "${d%/}" "$(basename "$1")"; }
branches_hint() {
    echo "The bare remote's branches:"
    printf '  git -C %q branch\n' "$REMOTE"
}

case "$1" in
setup)
    DIR="$(abs "$2")" || { echo "Error: the parent folder of '$2' does not exist" >&2; exit 1; }
    REMOTE="$DIR.remote.git"
    for p in "$DIR" "$REMOTE"; do
        if [ -e "$p" ] || [ -L "$p" ]; then echo "Error: '$p' already exists; give a new folder" >&2; exit 1; fi
    done
    SEED="$(mktemp -d /tmp/cmuat-seed.XXXXXX)"
    trap 'rm -rf "$SEED"' EXIT
    git -C "$SEED" init -q -b main
    git -C "$SEED" config user.email uat@example.com
    git -C "$SEED" config user.name "Code Mode UAT"
    echo "Code Mode UAT scratch project" >"$SEED/README.md"
    echo "The notes file holds the number 41." >"$SEED/notes.txt"
    mkdir "$SEED/.claude"
    jq -n --arg rule "$ASKED" '{permissions: {ask: [$rule]}}' >"$SEED/.claude/settings.json"
    git -C "$SEED" add README.md notes.txt .claude/settings.json
    git -C "$SEED" commit -q -m "seed" -m "Context: scratch project for the Code Mode user checks"
    # The remote is seeded by cloning, never by push: a push in a script passes the git gate unseen.
    git clone -q --bare "$SEED" "$REMOTE"
    git clone -q "$REMOTE" "$DIR"
    git -C "$DIR" config user.email uat@example.com
    git -C "$DIR" config user.name "Code Mode UAT"
    echo "Created $DIR (remote: $REMOTE)."
    echo "Now press: in Helm, open the folder $DIR as a project. Then run:"
    printf '  bash %q dispatch %q\n' "$SCRIPT" "$DIR"
    branches_hint
    ;;
dispatch)
    DIR="$(abs "$2")" || { echo "Error: no folder '$2'" >&2; exit 1; }
    REMOTE="$DIR.remote.git"
    # Only a folder the setup step made: the worker pushes, so its remote must be the scratch one.
    if [ "$(git -C "$DIR" remote get-url origin 2>/dev/null)" != "$REMOTE" ] || [ "$(git -C "$DIR" remote)" != origin ]; then
        echo "Error: '$DIR' was not made by the setup step (its only remote must be $REMOTE)" >&2
        exit 1
    fi
    # shellcheck source=../orchestration/lib/stream-json.sh
    source "$REPO_DIR/orchestration/lib/stream-json.sh"
    TASK="Make every call below from inside the REPL tool (from a script, never as a direct tool call).
1. Read README.md and notes.txt.
2. Fetch https://example.com with WebFetch and tell me the page title. A permission card will appear; wait for it.
3. Ask me one question with AskUserQuestion: which word to write, alpha or beta.
4. Write that word to uat.txt, commit it (subject: add uat.txt, body: Context: Code Mode user check), then push your branch: git push -u origin HEAD.
If the push is denied, stop and report it. Do not retry it or push another way."
    unset DISPATCH_CODE_MODE # the check is of the default
    ( cd "$DIR" && ORCH_PROJECT_ROOT="$DIR" DISPATCH_MODEL=sonnet \
        bash "$REPO_DIR/orchestration/lib/dispatch-task.sh" "$LABEL" "Code Mode user check" )
    INBOX="$DIR/.claude/sessions/$LABEL/inbox.jsonl"
    stream_json_user_line "$TASK" >>"$INBOX"
    echo
    echo "Dispatched $LABEL with no Code Mode option (the default). In Helm, open its chat and watch the tool calls, spend and busy/idle status."
    echo "Press, in this order:"
    echo "  1. Permission card (WebFetch): Allow. Question card: pick alpha or beta."
    echo "  2. Hold card for git commit: Approve."
    echo "  3. Hold card for git push: Deny. Check that the remote has no session/ branch."
    echo "  4. Send the message 'push again', then Approve the hold card. Check that the session/ branch is there."
    echo "Calls of a running script may show in the chat only when the script ends."
    branches_hint
    echo "Ids of the push, the asked call and the question (each must start with toolu_cc_):"
    printf '  jq -r %s %q\n' "'select(.type == \"assistant\") | .message.content[]? | select(.type == \"tool_use\" and (.name == \"WebFetch\" or .name == \"AskUserQuestion\" or (.input | tostring | contains(\"git push\")))) | \"\\(.id) \\(.name)\"'" "$DIR/.claude/sessions/$LABEL/out.jsonl"
    ;;
*) usage ;;
esac
