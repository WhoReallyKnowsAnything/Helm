#!/usr/bin/env bash
# worker-rules.sh -- builds the rules text a worker gets in its SYSTEM prompt.
#
# Why: Claude Code puts CLAUDE.md, ~/.claude/rules and the auto-memory index in
# user message 0, next to the per-worker task text. The prompt cache reads only
# up to the first byte that differs, so those ~15,000 tokens were written again
# for every worker. The same text in the system prompt is identical for every
# worker of a project, so it is read from the cache (docs/orchestrator/
# prompt-cache-report-2026-11-24.md). CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 stops
# Claude Code from adding the same files to message 0 (so each rule appears once).
#
# Sources, in Claude Code's own order: user CLAUDE.md plus its @imports,
# ~/.claude/rules/**/*.md (sorted), ~/.claude/AGENTS.md, then the project's
# CLAUDE.md, .claude/CLAUDE.md, CLAUDE.local.md, .claude/rules/**/*.md, and the
# project's auto-memory MEMORY.md (first 200 lines, as Claude Code loads it).
# No path inside the text depends on the worker (project root only, never the
# worktree), so two workers of one project get identical bytes.
# shortcut: project files are read from the main checkout, not the worker's
# worktree; a branch that edits CLAUDE.md is not seen until it merges.

# _wr_block path description: prints one "Contents of" block, nothing when the
# file is missing or empty. Same wording as Claude Code's own block.
_wr_block() {
    [[ -s "$1" ]] || return 0
    # prompt-text:begin
    printf 'Contents of %s (%s):\n\n' "$1" "$2"
    # prompt-text:end
    cat "$1"
    printf '\n\n'
}
# _wr_with_imports path description: the file, then each "@file" import line.
_wr_with_imports() {
    local f="$1" desc="$2" line imp
    _wr_block "$f" "$desc"
    [[ -r "$f" ]] || return 0
    while IFS= read -r line; do
        [[ "$line" =~ ^@([^[:space:]]+)$ ]] || continue
        imp="${BASH_REMATCH[1]}"
        [[ "$imp" == "~/"* ]] && imp="$HOME/${imp#\~/}"
        [[ "$imp" == /* ]] || imp="$(dirname "$f")/$imp"
        _wr_block "$imp" "$desc"
    done < "$f"
}
# _wr_paths file: the "paths:" patterns of the file's frontmatter, joined by ", ";
# nothing when the file has none.
_wr_paths() {
    awk '
        function add(v) { gsub(/["\047]/, "", v); if (v != "") out = out (out == "" ? "" : ", ") v }
        NR == 1 { if ($0 != "---") exit; next }
        $0 == "---" { closed = 1; exit }
        /^paths:/ { p = 1; v = $0; sub(/^paths:[ \t]*/, "", v); sub(/^\[/, "", v); sub(/\]$/, "", v); add(v); next }
        p && /^[ \t]*-[ \t]/ { v = $0; sub(/^[ \t]*-[ \t]+/, "", v); add(v); next }
        /^[^ \t]/ { p = 0 }
        END { if (closed && out != "") print out }
    ' "$1"
}
# _wr_dir_rules dir description: every *.md under dir, sorted by path. A file with "paths:"
# is only listed: the worker reads it when it touches a matching file.
_wr_dir_rules() {
    local f pats scoped=""
    [[ -d "$1" ]] || return 0
    while IFS= read -r f; do
        pats="$(_wr_paths "$f")"
        if [[ -n "$pats" ]]; then scoped="$scoped- $f: $pats"$'\n'; else _wr_block "$f" "$2"; fi
    done < <(find "$1" -type f -name '*.md' | LC_ALL=C sort)
    [[ -n "$scoped" ]] || return 0
    # prompt-text:begin
    printf 'Path-scoped rules (%s), not loaded here. Before you write, edit or review a file that matches a pattern (path from the repository root), read every rule file listed for it and obey it.\n%s\n' "$2" "$scoped"
    # prompt-text:end
}
# _wr_memory_index mem snap: prints the first 200 lines of the memory index (what Claude Code
# loads), read from a snapshot that is refreshed at most every WORKER_MEMORY_INDEX_MIN minutes
# (default 180). Every wrap-up edits the index, and one changed byte makes the prompt cache
# write the whole system prompt (about 30,000 tokens) again for the next worker. Measured on
# 2026-12-14..21: 28 of 54 same-project, same-model workers started under 1 hour apart differed
# only here. Cost: a worker sees an index up to that many minutes old. The memory files stay
# current, so the worker can still read them.
# shortcut: the snapshot's age is its mtime, so a hand edit of it also restarts the clock.
_wr_memory_index() {
    local mem="$1" snap="$2" tmp
    if [[ -s "$snap" && -n "$(find "$snap" -mmin "-${WORKER_MEMORY_INDEX_MIN:-180}" 2>/dev/null)" ]]; then
        cat "$snap"; return 0
    fi
    if tmp="$(mktemp "$snap.XXXXXX" 2>/dev/null)" && head -n 200 "$mem" > "$tmp" && mv -f "$tmp" "$snap"; then
        cat "$snap"; return 0
    fi
    rm -f "${tmp:-}"
    head -n 200 "$mem"
}
# orchestrator_name_sentence orch_name: prints the sentence that names the worker's
# orchestrator, with no trailing newline. The one source: the rules text below and
# the legacy launch in dispatch-task.sh both call it.
orchestrator_name_sentence() {
    # prompt-text:begin
    printf 'Your orchestrator session name in the peer roster is: %s. Use exactly this name as the SendMessage target for the orchestrator. Never use the bare name dashboard.' "$1"
    # prompt-text:end
}
# build_worker_rules_text project_root orch_name: prints the full text.
build_worker_rules_text() {
    local root="$1" orch="$2" home="${HOME:?}" slug mem
    # prompt-text:begin
    if [[ -n "$orch" ]]; then
        orchestrator_name_sentence "$orch"
        printf '\n\n'
    fi
    printf 'Codebase and user instructions are shown below. Be sure to adhere to these instructions. IMPORTANT: These instructions OVERRIDE any default behavior and you MUST follow them exactly as written.\n\n'
    _wr_with_imports "$home/.claude/CLAUDE.md" "user's private global instructions for all projects"
    _wr_dir_rules "$home/.claude/rules" "user's private global instructions for all projects"
    _wr_block "$home/.claude/AGENTS.md" "project instructions, checked into the codebase"
    _wr_with_imports "$root/CLAUDE.md" "project instructions, checked into the codebase"
    _wr_with_imports "$root/.claude/CLAUDE.md" "project instructions, checked into the codebase"
    _wr_with_imports "$root/CLAUDE.local.md" "user's private project instructions, not checked in"
    _wr_dir_rules "$root/.claude/rules" "project instructions, checked into the codebase"
    slug="$(printf '%s' "$root" | sed 's/[^A-Za-z0-9]/-/g')"
    mem="$home/.claude/projects/$slug/memory/MEMORY.md"
    if [[ -s "$mem" ]]; then
        printf "Contents of %s (user's auto-memory, persists across conversations):\n\n" "$mem"
        _wr_memory_index "$mem" "$root/.claude/worker-memory-index.md"
        printf '\n'
    fi
    # prompt-text:end
}
# worker_addendum_path model prompts_dir: prints the path of the model family's addendum
# file, or nothing for an unknown or empty model (D-08). One trailing [1m] is stripped.
# It picks the file only; the launch builder reads it. Every caller shares this one copy.
worker_addendum_path() {
    local fam="${1%\[1m\]}" f
    case "$fam" in sonnet|opus|haiku|ergo) ;; *) return 0 ;; esac
    f="$2/worker-addendum-$fam.md"
    [[ -r "$f" ]] && printf '%s' "$f"
    return 0
}
# worker_rules_file project_root orch_name: writes the text to
# <project_root>/.claude/worker-rules.md (only when the bytes changed, via an
# atomic rename, so concurrent dispatches never see a half-written file) and
# prints that path. Fails when the file cannot be written: the caller then
# launches the old way (rules in message 0).
worker_rules_file() {
    local root="$1" orch="$2" out tmp
    out="$root/.claude/worker-rules.md"
    mkdir -p "$root/.claude" 2>/dev/null || return 1
    tmp="$(mktemp "$root/.claude/worker-rules.XXXXXX")" || return 1
    if ! build_worker_rules_text "$root" "$orch" > "$tmp" || ! [[ -s "$tmp" ]]; then
        rm -f "$tmp"; return 1
    fi
    if cmp -s "$tmp" "$out" 2>/dev/null; then rm -f "$tmp"; else mv -f "$tmp" "$out" || { rm -f "$tmp"; return 1; }; fi
    printf '%s' "$out"
}
