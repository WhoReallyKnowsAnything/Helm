#!/bin/bash
# bench/lib/prompt-hash.sh [--root DIR]  |  bench/lib/prompt-hash.sh --files PATH...
# Prints one JSON object on stdout, {promptHash, parts:[{name, files, sha256}]}, and nothing else there.
# Only file bytes go in (no path, date or git state), so the hash is the same in a shallow CI checkout.
#
# Helm's covered set, four parts in this order (DIR defaults to the repository root):
#   orchestrator-prompt  orchestration/prompts/task-drafting-mode.md, then every orchestration/prompts/dashboard-*.md
#                        (sections moved out of it) in C-locale name order, bytes concatenated
#   worker-prompt        every orchestration/prompts/worker-*.md, C-locale name order, bytes concatenated
#   dispatch-text        lines between marker pairs in orchestration/lib/dispatch-task.sh
#   worker-rules-text    lines between marker pairs in orchestration/lib/worker-rules.sh
# A marker line is only optional leading whitespace plus `# prompt-text:begin` or `# prompt-text:end`;
# marker lines themselves are left out of the digest. promptHash is the sha256 of one
# "<name> <digest>" line per part, each newline-terminated.
# --files hashes paths the user wrote: one part per path, in the order given, name and files = the path.
# Exit 2 with a stderr line naming the file: missing or unreadable file, no worker-*.md, a marked
# script with no pair, begin without end, end without begin, begin inside an open pair, --files without a path.
# Bash 3.2.

set -u
export LC_ALL=C
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$HERE/../.." && pwd)"

die() { echo "prompt-hash: $*" >&2; exit 2; }
sha() { shasum -a 256 | awk '{print $1}'; }
readable() { [ -f "$1" ] && [ -r "$1" ] || die "$1: missing or unreadable"; }

TMP="$(mktemp)" || exit 2
trap 'rm -f "$TMP"' EXIT

PARTS='[]'
HASH_LINES=''
# add_part NAME DIGEST FILE...
add_part() {
  local name="$1" digest="$2"; shift 2
  local files
  files="$(printf '%s\n' "$@" | jq -R . | jq -sc .)"
  PARTS="$(printf '%s' "$PARTS" | jq -c --arg n "$name" --arg s "$digest" --argjson f "$files" '. + [{name:$n, files:$f, sha256:$s}]')"
  HASH_LINES="${HASH_LINES}${name} ${digest}"$'\n'
}

# marked_region FILE: print the lines inside every marker pair, or die on a broken or missing pair.
marked_region() {
  readable "$1"
  awk -v f="$1" '
    function bad(m) { print "prompt-hash: " f ": " m > "/dev/stderr"; failed = 1; exit 2 }
    /^[[:space:]]*# prompt-text:begin$/ { if (open) bad("begin inside an open pair (line " NR ")"); open = 1; pairs++; next }
    /^[[:space:]]*# prompt-text:end$/   { if (!open) bad("end without begin (line " NR ")"); open = 0; next }
    open { print }
    END { if (failed) exit 2
          if (open) bad("begin without end")
          if (!pairs) bad("no prompt-text marker pair") }
  ' "$1" > "$TMP" || exit 2
}

if [ "${1-}" = "--files" ]; then
  shift
  [ $# -gt 0 ] || die "--files needs at least one path"
  for p in "$@"; do readable "$p"; done
  for p in "$@"; do add_part "$p" "$(sha < "$p")" "$p"; done
else
  if [ "${1-}" = "--root" ]; then root="${2-}"; [ -d "$root" ] || die "--root: no such directory: $root"; shift 2; fi
  [ $# -eq 0 ] || die "unexpected argument: $1"
  prompts="orchestration/prompts"
  orch="$prompts/task-drafting-mode.md"
  for f in "$root/$prompts"/dashboard-*.md; do [ -e "$f" ] && orch="$orch $prompts/${f##*/}"; done
  for o in $orch; do readable "$root/$o"; done
  # shellcheck disable=SC2086
  add_part orchestrator-prompt "$(cd "$root" && cat $orch | sha)" $orch

  workers=''
  for f in "$root/$prompts"/worker-*.md; do [ -e "$f" ] && workers="$workers $prompts/${f##*/}"; done
  [ -n "$workers" ] || die "$root/$prompts: no worker-*.md file"
  for w in $workers; do readable "$root/$w"; done
  # shellcheck disable=SC2086
  add_part worker-prompt "$(cd "$root" && cat $workers | sha)" $workers

  for pair in dispatch-text:dispatch-task.sh worker-rules-text:worker-rules.sh; do
    rel="orchestration/lib/${pair#*:}"
    marked_region "$root/$rel"
    add_part "${pair%%:*}" "$(sha < "$TMP")" "$rel"
  done
fi

jq -nc --arg h "$(printf '%s' "$HASH_LINES" | sha)" --argjson p "$PARTS" '{promptHash:$h, parts:$p}'
