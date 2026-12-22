#!/bin/bash
# orchestration/lib/revert-scan.sh
# Usage: revert-scan.sh <project root>
# Phase 7 (D-11): for each merged branch recorded in <root>/.claude/merged-tips.tsv
# (label, branch tip, merge head), logs one `reverted branch` line per revert
# commit on the base branch that names the tip or the merge head. A revert is
# logged once: its first 12 characters already in the failure log skips it.
# Run, not sourced. Prints nothing and exits 0 on every path: a scan that cannot
# finish must not change the run that started it. No `set -e`.

source "$(dirname "${BASH_SOURCE[0]}")/failure-log.sh" 2>/dev/null || exit 0

revert_scan() {
    local root="$1" tips log base label tip head extra sha rev short subj path stat tried
    local re='^[0-9a-f]{40}$'
    tips="$root/.claude/merged-tips.tsv"
    log="$root/.claude/failure-log.jsonl"
    [[ -n "$root" && -s "$tips" ]] || return 0
    declare -f failure_log_append >/dev/null 2>&1 || return 0
    # The base is the branch checked out in the main checkout, as merge-review.sh resolves it.
    base=$(git -C "$root" symbolic-ref --short -q HEAD 2>/dev/null) || return 0
    [[ -n "$base" ]] || return 0
    while IFS=$'\t' read -r label tip head extra; do
        [[ "$tip" =~ $re && "$head" =~ $re ]] || continue
        for sha in "$tip" "$head"; do
            # git words a revert commit and a revert merge commit alike ("This reverts commit <sha>").
            while read -r rev; do
                [[ "$rev" =~ $re ]] || continue
                short="${rev:0:12}"
                grep -qF "$short" "$log" 2>/dev/null && continue
                subj=$(git -C "$root" log -1 --format=%s "$rev" 2>/dev/null)
                path=$(git -C "$root" diff-tree --no-commit-id --name-only -r "$rev" 2>/dev/null | head -n 1)
                stat=$(git -C "$root" show --shortstat --format= "$rev" 2>/dev/null | sed '/^[[:space:]]*$/d')
                tried=""
                [[ -n "$stat" ]] && tried="reverted changes: $stat"
                failure_log_append "$root" "reverted branch" "reverted on $base: $short $subj" \
                    "$path" "$label" revert-scan "$tried"
            done < <(git -C "$root" log "$base" --fixed-strings --grep="This reverts commit $sha" --format=%H -- 2>/dev/null)
        done
    done < "$tips"
    return 0
}

revert_scan "${1-}" >/dev/null 2>&1
exit 0
