#!/usr/bin/env bash
# Prompt audit check (Phase 6, D-11, D-12). Usage: bash bench/lib/audit-check.sh [--root DIR]
# Reads DIR/docs/orchestrator/prompt-audit-baseline.txt (line "commit <40 hex>") and
# DIR/docs/orchestrator/prompt-audit.md (one "### " block per rule: Status, File, Text, Reason, Origin).
# Exit 0 clean, 1 on any FAIL line, 2 when an input is unusable. bash 3.2: no mapfile, no assoc arrays.
set -u

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
while [ $# -gt 0 ]; do
    case "$1" in
        --root) [ $# -ge 2 ] || { echo "audit-check: --root needs a directory" >&2; exit 2; }; ROOT="$2"; shift 2 ;;
        *) echo "audit-check: unknown argument: $1" >&2; exit 2 ;;
    esac
done
ROOT="$(cd "$ROOT" 2>/dev/null && pwd)" || { echo "audit-check: no such directory: $ROOT" >&2; exit 2; }

BASEF="$ROOT/docs/orchestrator/prompt-audit-baseline.txt"
LISTF="$ROOT/docs/orchestrator/prompt-audit.md"
[ -r "$BASEF" ] || { echo "audit-check: cannot read $BASEF" >&2; exit 2; }
[ -r "$LISTF" ] || { echo "audit-check: cannot read $LISTF" >&2; exit 2; }
BC="$(grep -E '^commit [0-9a-f]{40}[[:space:]]*$' "$BASEF" | head -n 1 | awk '{print $2}')"
[ -n "$BC" ] || { echo "audit-check: no 'commit <40 hex>' line in $BASEF" >&2; exit 2; }

g() { git -C "$ROOT" "$@" </dev/null; }
trim() { local v="$1"; v="${v#"${v%%[![:space:]]*}"}"; v="${v%"${v##*[![:space:]]}"}"; printf '%s' "$v"; }
fail() { printf 'FAIL: %s: %s\n' "$1" "$2"; FAILS=$((FAILS + 1)); }
# Prints $1 (a path under ROOT) as it is now. The dashboard-*.md files hold sections moved out of
# task-drafting-mode.md, so they are part of it here.
now_text() {
    local d
    cat "$ROOT/$1" 2>/dev/null
    [ "$1" = orchestration/prompts/task-drafting-mode.md ] || return 0
    for d in "$ROOT"/orchestration/prompts/dashboard-*.md; do [ ! -e "$d" ] || cat "$d"; done
}
# Lines of now_text $2 holding fixed text $1; prints 0 for a missing file.
count_now() { local n; n="$(now_text "$2" | grep -cF -e "$1")"; printf '%s' "${n:-0}"; }
count_base() { local n; n="$(g show "$BC:$2" 2>/dev/null | grep -cF -e "$1")"; printf '%s' "${n:-0}"; }

FAILS=0; N=0; K=0; R=0; RM=""
NL=$'\n'
if g cat-file -e "$BC^{commit}" 2>/dev/null; then HIST=1; else
    HIST=0; echo "SKIP: history checks: baseline ${BC:0:12} not in this checkout"
fi

reset_entry() { head=""; nstatus=0; status=""; nfile=0; file=""; norigin=0; origin=""; nreason=0; reason=""; ntext=0; nempty=0; texts=""; }

finish_entry() {
    local h="${head:-<unnamed entry>}" t full nowc basec
    N=$((N + 1))
    # One: shape.
    [ "$nstatus" -eq 1 ] || fail "$h" "needs exactly one Status line (found $nstatus)"
    case "$status" in
        kept) K=$((K + 1)) ;;
        removed) R=$((R + 1)) ;;
        *) [ "$nstatus" -eq 1 ] && fail "$h" "Status must be kept or removed, got: $status" ;;
    esac
    [ "$nfile" -eq 1 ] || fail "$h" "needs exactly one File line (found $nfile)"
    if [ "$nfile" -eq 1 ]; then
        case "$file" in
            ''|/*|*..*) fail "$h" "File is not a repository path: $file"; file="" ;;
            *) if [ ! -f "$ROOT/$file" ] && ! { [ "$HIST" -eq 1 ] && g cat-file -e "$BC:$file" 2>/dev/null; }; then
                   fail "$h" "File exists neither now nor at the baseline: $file"
               fi ;;
        esac
    fi
    { [ "$ntext" -ge 1 ] && [ "$nempty" -eq 0 ]; } || fail "$h" "needs at least one Text line and no empty one"
    [ "$nreason" -ge 1 ] && [ -n "$reason" ] || fail "$h" "needs a non-empty Reason"
    [ "$norigin" -eq 1 ] || fail "$h" "needs exactly one Origin line (found $norigin)"
    if [ "$norigin" -eq 1 ] && ! [[ "$origin" =~ ^[0-9a-f]{7,40}$ ]]; then
        fail "$h" "Origin is not 7 to 40 lowercase hex characters: $origin"; origin=""
    fi
    # Two: kept text is still in the file.
    if [ "$status" = kept ] && [ -n "$file" ]; then
        while IFS= read -r t; do
            [ -n "$t" ] || continue
            [ "$(count_now "$t" "$file")" -gt 0 ] || fail "$h" "kept text is gone from $file: ${t:0:60}"
        done <<EOF
$texts
EOF
    fi
    [ "$status" = removed ] && [ -n "$file" ] && while IFS= read -r t; do
        [ -n "$t" ] && RM="$RM$file|$t$NL"
    done <<EOF
$texts
EOF
    [ "$HIST" -eq 1 ] || return 0
    # Three: origin is a real commit at or before the baseline.
    if [ "$norigin" -eq 1 ] && [ -n "$origin" ]; then
        if full="$(g rev-parse --verify -q "$origin^{commit}" 2>/dev/null)"; then
            g merge-base --is-ancestor "$full" "$BC" || fail "$h" "Origin is not an ancestor of the baseline commit: $origin"
        else
            fail "$h" "Origin names no commit in this repository: $origin"
        fi
    fi
    # Four: a removed text sits on fewer lines than at the baseline.
    if [ "$status" = removed ] && [ -n "$file" ]; then
        while IFS= read -r t; do
            [ -n "$t" ] || continue
            nowc="$(count_now "$t" "$file")"; basec="$(count_base "$t" "$file")"
            [ "$nowc" -lt "$basec" ] || fail "$h" "removed text is on $nowc lines now, $basec at baseline: ${t:0:60}"
        done <<EOF
$texts
EOF
    fi
    return 0
}

in_block=0
reset_entry
while IFS= read -r line <&3 || [ -n "$line" ]; do
    case "$line" in
        '## '*|'### '*)
            [ "$in_block" -eq 1 ] && finish_entry
            in_block=0
            case "$line" in '### '*) in_block=1; reset_entry; head="${line#\#\#\# }" ;; esac
            continue ;;
    esac
    [ "$in_block" -eq 1 ] || continue
    case "$line" in
        Status:*) nstatus=$((nstatus + 1)); status="$(trim "${line#Status:}")" ;;
        File:*) nfile=$((nfile + 1)); file="$(trim "${line#File:}")" ;;
        Reason:*) nreason=$((nreason + 1)); reason="$(trim "${line#Reason:}")" ;;
        Origin:*) norigin=$((norigin + 1)); origin="$(trim "${line#Origin:}")" ;;
        Text:*)
            t="${line#Text:}"; t="${t# }"; ntext=$((ntext + 1))
            if [ -z "$(trim "$t")" ]; then nempty=$((nempty + 1)); else texts="$texts$t$NL"; fi ;;
    esac
done 3<"$LISTF"
[ "$in_block" -eq 1 ] && finish_entry

# Five: every line a covered prompt lost since the baseline has a removed entry.
if [ "$HIST" -eq 1 ]; then
    for f in $(g ls-tree --name-only "$BC" orchestration/prompts/ 2>/dev/null); do
        case "$f" in orchestration/prompts/task-drafting-mode.md|orchestration/prompts/worker-*.md) ;; *) continue ;; esac
        lost="$({ g show "$BC:$f" | sed 's/^/B/'; now_text "$f" | sed 's/^/N/'; } | awk '
            function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
            { l = trim(substr($0, 2)); if (l == "") next; if (substr($0, 1, 1) == "B") b[l]++; else n[l]++ }
            END { for (l in b) if (b[l] > n[l] + 0) print l }' | sort)"
        [ -n "$lost" ] || continue
        while IFS= read -r l; do
            hit=0
            while IFS= read -r rec; do
                [ -n "$rec" ] && [ "${rec%%|*}" = "$f" ] || continue
                rt="${rec#*|}"
                if [[ "$l" == *"$rt"* || "$rt" == *"$l"* ]]; then hit=1; break; fi
            done <<EOF
$RM
EOF
            [ "$hit" -eq 1 ] || fail "removed with no audit entry" "$f: ${l:0:80}"
        done <<EOF
$lost
EOF
    done
fi

# Six: the covered text together is smaller than the baseline (D-12). One file may grow while the others shrink by more.
# The task-drafting-mode.md size is the joined bytes with its dashboard-*.md files.
# Addenda sit outside the sum. worker-rules.sh counts the text between prompt-text marker pairs, marker lines left out.
size_base() { grep -E "^$1 $2 [0-9]+[[:space:]]*\$" "$BASEF" | head -n 1 | awk '{print $3}'; }
SZ_NOW=0; SZ_BASE=0
for f in orchestration/prompts/task-drafting-mode.md orchestration/prompts/worker-dependency-awareness.md; do
    b="$(size_base bytes "$f")"
    [ -n "$b" ] || { echo "audit-check: no 'bytes $f <n>' line in $BASEF" >&2; exit 2; }
    [ -r "$ROOT/$f" ] || { echo "audit-check: cannot read $ROOT/$f" >&2; exit 2; }
    n="$(now_text "$f" | wc -c | tr -d ' ')"
    echo "size: $f $n baseline $b"; SZ_NOW=$((SZ_NOW + n)); SZ_BASE=$((SZ_BASE + b))
done
f=orchestration/lib/worker-rules.sh
b="$(size_base region-bytes "$f")"
[ -n "$b" ] || { echo "audit-check: no 'region-bytes $f <n>' line in $BASEF" >&2; exit 2; }
[ -r "$ROOT/$f" ] || { echo "audit-check: cannot read $ROOT/$f" >&2; exit 2; }
n="$(LC_ALL=C awk '
    /^[[:space:]]*# prompt-text:begin$/ { open = 1; pairs++; next }
    /^[[:space:]]*# prompt-text:end$/ { open = 0; next }
    open { bytes += length($0) + 1 }
    END { if (pairs) print bytes + 0 }' "$ROOT/$f")"
[ -n "$n" ] || { echo "audit-check: no prompt-text marker pair in $ROOT/$f" >&2; exit 2; }
echo "size: $f $n baseline $b"; SZ_NOW=$((SZ_NOW + n)); SZ_BASE=$((SZ_BASE + b))
echo "size: total $SZ_NOW baseline $SZ_BASE"
[ "$SZ_NOW" -lt "$SZ_BASE" ] || { echo "FAIL: covered prompt text $SZ_NOW bytes, not smaller than the recorded baseline $SZ_BASE"; FAILS=$((FAILS + 1)); }

[ "$FAILS" -eq 0 ] || exit 1
echo "ok: $N entries ($K kept, $R removed)"
