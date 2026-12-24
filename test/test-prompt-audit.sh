#!/usr/bin/env bash
# Prompt audit check (bench/lib/audit-check.sh): each case builds a stand-in git repository
# (two commits, then edits) and passes --root, so no case touches the real tree.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHK="$ROOT/bench/lib/audit-check.sh"
pass=0; fail=0
ok() { if eval "$2"; then echo "PASS: $1"; pass=$((pass+1)); else echo "FAIL: $1"; fail=$((fail+1)); fi; }

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
R="$T/repo"
P=orchestration/prompts/task-drafting-mode.md
W=orchestration/prompts/worker-a.md
L="$R/docs/orchestrator/prompt-audit.md"
WD=orchestration/prompts/worker-dependency-awareness.md
WR=orchestration/lib/worker-rules.sh
GC() { git -C "$R" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@"; }
sz() { wc -c < "$R/$1" | tr -d ' '; }
# wbase <P bytes> <WD bytes> <region bytes>: the baseline file, naming the base commit in $B.
wbase() { printf '# stand-in baseline\ncommit %s\nbytes %s %s\nbytes %s %s\nregion-bytes %s %s\n' "$B" "$P" "$1" "$WD" "$2" "$WR" "$3" > "$R/docs/orchestrator/prompt-audit-baseline.txt"; }

# Fresh stand-in: c1 holds the rules, base adds Rule C, the baseline file names base, the list is empty.
fresh() {
    rm -rf "$R"; mkdir -p "$R/orchestration/prompts" "$R/docs/orchestrator"; git -C "$R" init -q
    printf 'Rule A: never auto-dispatch\n  Rule B: escalation text\nDup rule: say it once\nDup rule: say it once\n' > "$R/$P"
    printf 'Worker rule one\n' > "$R/$W"
    mkdir -p "$R/orchestration/lib"
    printf 'WD one\n' > "$R/$WD"
    printf 'f() {\n  # prompt-text:begin\n  echo "abc"\n  # prompt-text:end\n}\n' > "$R/$WR"
    GC add -A; GC commit -q -m c1
    printf 'Rule C: keep me\n' >> "$R/$P"
    GC add -A; GC commit -q -m base
    B="$(git -C "$R" rev-parse HEAD)"
    wbase $(( $(sz $P) + 1000 )) 7 13   # slack on the first file, so only the size cases hit the size check
    printf '# List\n\nprose\n\n## Entries\n' > "$L"
    o="$(origin 'Rule A' $P)"
}
# origin <text> <file>: the earliest commit that added the text, as D-11 asks.
origin() { git -C "$R" log -S"$1" --reverse --format=%H -- "$2" | head -1; }
# ent <heading> <line>...: append one entry block, one given line per row.
ent() { local h="$1" l; shift; { printf '\n### %s\n\n' "$h"; for l in "$@"; do printf '%s\n' "$l"; done; } >> "$L"; }
run() { out="$(bash "$CHK" --root "$R" 2>&1)"; rc=$?; last="${out##*$'\n'}"; }

fresh; run
ok "clean tree, empty list: exit 0 and an ok line" '[[ $rc -eq 0 && "$last" == "ok: 0 entries (0 kept, 0 removed)" ]]'

fresh; printf 'Rule A: never auto-dispatch\nDup rule: say it once\nDup rule: say it once\nRule C: keep me\n' > "$R/$P"; run
ok "removed line, no entry: exit 1 naming file and line start" '[[ $rc -eq 1 && "$out" == *"FAIL: removed with no audit entry: $P: Rule B: escalation text"* ]]'

fresh; printf 'Rule A: never auto-dispatch\nDup rule: say it once\nDup rule: say it once\nRule C: keep me\n' > "$R/$P"
ent "rule b" "Status: removed" "File: $P" "Text: Rule B: escalation text" "Reason: restates rule A." "Origin: $(origin 'Rule B: escalation' $P)"; run
ok "same removal with a removed entry: exit 0" '[[ $rc -eq 0 && "$last" == "ok: 1 entries (0 kept, 1 removed)" ]]'

fresh; printf 'Rule A: never auto-dispatch\n  Rule B: escalation text\nDup rule: say it once\nRule C: keep me\n' > "$R/$P"; run
ok "rule twice at baseline, once now, no entry: exit 1" '[[ $rc -eq 1 && "$out" == *"removed with no audit entry: $P: Dup rule"* ]]'
ent "dup" "Status: removed" "File: $P" "Text: Dup rule: say it once" "Reason: said twice." "Origin: $(origin 'Dup rule' $P)"; run
ok "rule twice at baseline, once now, with an entry: exit 0" '[[ $rc -eq 0 ]]'

fresh
ent "no reason" "Status: kept" "File: $P" "Text: Rule A" "Origin: $o"; run
ok "entry without Reason: exit 1" '[[ $rc -eq 1 && "$out" == *"Reason"* ]]'
fresh; ent "bad origin" "Status: kept" "File: $P" "Text: Rule A" "Reason: boundary." "Origin: not-a-hash"; run
ok "non-hex Origin: exit 1" '[[ $rc -eq 1 && "$out" == *"Origin is not"* ]]'
fresh; ent "no status" "File: $P" "Text: Rule A" "Reason: boundary." "Origin: $o"; run
ok "entry without Status: exit 1" '[[ $rc -eq 1 && "$out" == *"Status"* ]]'
fresh; ent "unknown file" "Status: kept" "File: orchestration/prompts/nope.md" "Text: Rule A" "Reason: boundary." "Origin: $o"; run
ok "unknown File: exit 1" '[[ $rc -eq 1 && "$out" == *"nope.md"* ]]'

fresh; ent "rule a" "Status: kept" "File: $P" "Text: Rule A: never auto" "Reason: boundary." "Origin: $o"; run
ok "kept entry with its text in place: exit 0" '[[ $rc -eq 0 && "$last" == "ok: 1 entries (1 kept, 0 removed)" ]]'
printf 'Rule B: escalation text\nDup rule: say it once\nDup rule: say it once\nRule C: keep me\n' > "$R/$P"
run
ok "kept entry whose text was deleted: exit 1" '[[ $rc -eq 1 && "$out" == *"kept text is gone"* ]]'

fresh; ent "claimed" "Status: removed" "File: $P" "Text: Rule C" "Reason: claimed, not made." "Origin: $(origin 'Rule C' $P)"; run
ok "removed entry whose text is still on the same number of lines: exit 1" '[[ $rc -eq 1 && "$out" == *"removed text is on 1 lines now, 1 at baseline"* ]]'

fresh; ent "ghost" "Status: kept" "File: $P" "Text: Rule A" "Reason: boundary." "Origin: 0123456789abcdef0123456789abcdef01234567"; run
ok "valid hex that names no commit: exit 1" '[[ $rc -eq 1 && "$out" == *"names no commit"* ]]'
fresh; printf 'later\n' > "$R/later.txt"; GC add -A; GC commit -q -m later
ent "later" "Status: kept" "File: $P" "Text: Rule A" "Reason: boundary." "Origin: $(git -C "$R" rev-parse HEAD)"; run
ok "origin later than the baseline: exit 1" '[[ $rc -eq 1 && "$out" == *"not an ancestor"* ]]'

fresh; B="$(printf 'ab%.0s' $(seq 1 20))"; wbase $(( $(sz $P) + 1000 )) 7 13
ent "shape" "Status: kept" "File: $P" "Text: Rule A" "Reason: boundary." "Origin: $o"; run
ok "baseline not in repository, shape fine: SKIP line, exit 0" '[[ $rc -eq 0 && "$out" == *"SKIP: history checks: baseline abababababab"* ]]'
ent "bad" "Status: kept" "File: $P" "Text: Rule A" "Origin: $o"; run
ok "baseline not in repository, shape error: still exit 1" '[[ $rc -eq 1 && "$out" == *"SKIP:"* && "$out" == *"Reason"* ]]'

fresh; rm "$R/docs/orchestrator/prompt-audit-baseline.txt"; run
ok "missing baseline file: exit 2" '[[ $rc -eq 2 ]]'
fresh; printf '# nothing\n' > "$R/docs/orchestrator/prompt-audit-baseline.txt"; run
ok "baseline without a commit line: exit 2" '[[ $rc -eq 2 ]]'

# Size check (D-12): the three covered texts together against the baseline, in the stand-in's own bytes.
fresh; wbase "$(sz $P)" "$(sz $WD)" 13; run
ok "size: covered text equal to the baseline: exit 1, not smaller" '[[ $rc -eq 1 && "$out" == *"FAIL: covered prompt text"*"not smaller"* ]]'
fresh; wbase $(( $(sz $P) + 1 )) "$(sz $WD)" 13; run
ok "size: one byte smaller in total: exit 0 and a total line" '[[ $rc -eq 0 && "$out" == *"size: total"*"baseline"* ]]'
fresh; p0="$(sz $P)"; printf 'x\n' >> "$R/$WD"
printf 'f() {\n  # prompt-text:begin\n  echo\n  # prompt-text:end\n}\n' > "$R/$WR"; wbase "$p0" 7 13; run
ok "size: one file larger, another smaller by more: exit 0" '[[ $rc -eq 0 ]]'
fresh; p0="$(sz $P)"; printf 'x\n' >> "$R/$WD"; wbase "$p0" 7 13; run
ok "size: one file larger and the total larger: exit 1" '[[ $rc -eq 1 && "$out" == *"not smaller"* ]]'
fresh; printf 'f() { :; }\n' > "$R/$WR"; run
ok "size: worker-rules.sh without markers: exit 2 naming it" '[[ $rc -eq 2 && "$out" == *"worker-rules.sh"* ]]'
fresh; printf '# stand-in baseline\ncommit %s\nbytes %s 1\n' "$B" "$P" > "$R/docs/orchestrator/prompt-audit-baseline.txt"; run
ok "size: baseline without the lines the check needs: exit 2" '[[ $rc -eq 2 ]]'

# dashboard-*.md files are part of task-drafting-mode.md: sections moved there are not lost.
D=orchestration/prompts/dashboard-x.md
# moved <dashboard line>: Rule B leaves the prompt, dashboard-x.md holds the given line.
moved() { fresh; printf 'Rule A: never auto-dispatch\nDup rule: say it once\nDup rule: say it once\nRule C: keep me\n' > "$R/$P"; printf '%s\n' "$1" > "$R/$D"; }
moved '  Rule B: escalation text'; run
ok "line moved to dashboard-x.md, no entry: exit 0" '[[ $rc -eq 0 ]]'
moved 'Other text'; run
ok "line in neither file: exit 1 naming it" '[[ $rc -eq 1 && "$out" == *"FAIL: removed with no audit entry: $P: Rule B: escalation text"* ]]'
moved '  Rule B: escalation text'
ent "rule b" "Status: kept" "File: $P" "Text: Rule B: escalation text" "Reason: boundary." "Origin: $(origin 'Rule B: escalation' $P)"; run
ok "kept entry whose text sits only in dashboard-x.md: exit 0" '[[ $rc -eq 0 && "$last" == "ok: 1 entries (1 kept, 0 removed)" ]]'
fresh; p0="$(sz $P)"; printf 'x\n' > "$R/$D"; wbase $(( p0 + 1 )) "$(sz $WD)" 13; run
ok "size: dashboard-x.md bytes count in the file and the total" '[[ $rc -eq 1 && "$out" == *"size: $P $(( p0 + 2 )) baseline"* && "$out" == *"not smaller"* ]]'

out="$(bash "$CHK" 2>&1)"; rc=$?
ok "real tree: the audit list is true" '[[ $rc -eq 0 ]]'

echo "Results: $pass passed, $fail failed"; [[ $fail -eq 0 ]]
