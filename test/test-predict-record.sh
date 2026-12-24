#!/usr/bin/env bash
# bench/predict.sh: the prediction record's contents, the refusals that keep a prediction honest,
# and the no-rewrite rule. Hashing itself is test-prompt-hash.sh. Every case passes --root, so nothing
# lands in the repo's own bench/predictions.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
ok() { if eval "$2"; then echo "PASS: $1"; pass=$((pass+1)); else echo "FAIL: $1"; fail=$((fail+1)); fi; }
# shellcheck source=/dev/null
. "$ROOT/test/fixtures/prediction-fixture.sh"

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
P="$ROOT/bench/predict.sh"
rec() { jq -r "$1" "$2"; }

pf_make_root "$T/r"
want="$(bash "$ROOT/bench/lib/prompt-hash.sh" --root "$T/r")"
hash="$(printf '%s' "$want" | jq -r .promptHash)"
out="$(bash "$P" --expect "  cut the retry loop  " --root "$T/r" 2>"$T/err")"; rc=$?
f="$T/r/bench/predictions/${hash:0:12}/record.json"
ok "record written, exit 0, record path printed" '[[ $rc -eq 0 && "$out" == "$f" && -f "$f" ]]'
ok "schema, kind, trimmed statement, hash" '[[ "$(rec .schema "$f")" == 1 && "$(rec .kind "$f")" == helm && "$(rec .expectedFix "$f")" == "cut the retry loop" && "$(rec .promptHash "$f")" == "$hash" ]]'
ok "four parts equal the hash script parts" '[[ "$(jq -c .parts "$f")" == "$(printf "%s" "$want" | jq -c .parts)" && "$(rec ".parts|length" "$f")" == 4 ]]'
ok "outcomes and regressions are empty arrays" '[[ "$(jq -c "[.outcomes,.regressions]" "$f")" == "[[],[]]" ]]'
ok "createdAt is UTC to the second" '[[ "$(rec .createdAt "$f")" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]'

# A prediction is never rewritten once made.
sum="$(cksum < "$f")"
bash "$P" --expect "a different guess" --root "$T/r" >/dev/null 2>"$T/err"; rc=$?
ok "second run on the same hash exits 1 and names the record" '[[ $rc -eq 1 && "$(cat "$T/err")" == *record.json* ]]'
ok "the first record is byte-identical afterwards" '[[ "$(cksum < "$f")" == "$sum" ]]'

# A changed prompt is a new prediction in a new folder.
printf 'more worker text\n' >> "$T/r/orchestration/prompts/worker-dependency-awareness.md"
out2="$(bash "$P" --expect "second change" --root "$T/r" 2>/dev/null)"; rc=$?
ok "an edited worker prompt gives a second record in another folder" '[[ $rc -eq 0 && "$out2" != "$f" && -f "$out2" && "$(cksum < "$f")" == "$sum" ]]'

# Refusals write nothing at all.
for case_ in "empty:" "spaces:   " "newlines:$(printf ' \n\t\n')"; do
    pf_make_root "$T/e"
    bash "$P" --expect "${case_#*:}" --root "$T/e" >/dev/null 2>"$T/err"; rc=$?
    ok "${case_%%:*} statement: exit 1, message, no records folder" '[[ $rc -eq 1 && -s "$T/err" && ! -e "$T/e/bench/predictions" ]]'
    rm -rf "$T/e"
done
pf_make_root "$T/e"
bash "$P" --root "$T/e" >/dev/null 2>"$T/err"; rc=$?
ok "missing --expect: exit 1, message, no records folder" '[[ $rc -eq 1 && -s "$T/err" && ! -e "$T/e/bench/predictions" ]]'
printf '%s\n' 'echo a' 'dispatch text' > "$T/e/orchestration/lib/dispatch-task.sh"
bash "$P" --expect "x" --root "$T/e" >/dev/null 2>"$T/err"; rc=$?
ok "markers removed: exit 2, hash message on stderr, no file" '[[ $rc -eq 2 && "$(cat "$T/err")" == *dispatch-task.sh* && ! -e "$T/e/bench/predictions" ]]'

# Prompts the user writes: same record, kind user, outside the tracked folder, never blocking.
pf_make_root "$T/u"; mkdir -p "$T/proj"; printf 'my prompt\n' > "$T/proj/mine.md"
d="$(printf 'my prompt\n' | shasum -a 256 | awk '{print $1}')"
uout="$(cd "$T/proj" && bash "$P" --expect "tighten wording" --root "$T/u" mine.md 2>"$T/err")"; rc=$?
uhash="$(printf '%s\n' "mine.md $d" | shasum -a 256 | awk '{print $1}')"
uf="$T/proj/.claude/predictions/${uhash:0:12}/record.json"
ok "user file: exit 0, record under <cwd>/.claude/predictions" '[[ $rc -eq 0 && "$uout" == "$uf" && -f "$uf" ]]'
ok "user record: kind user, one part naming the path, own shasum, hand-built promptHash" '[[ "$(rec .kind "$uf")" == user && "$(rec ".parts|length" "$uf")" == 1 && "$(rec ".parts[0].files[0]" "$uf")" == mine.md && "$(rec ".parts[0].sha256" "$uf")" == "$d" && "$(rec .promptHash "$uf")" == "$uhash" ]]'
ok "nothing written under the stand-in tree's bench/predictions" '[[ ! -e "$T/u/bench/predictions" ]]'
(cd "$T/proj" && bash "$P" --expect "again" --records "$T/elsewhere" mine.md >/dev/null 2>&1); rc=$?
ok "--records overrides the folder" '[[ $rc -eq 0 && -f "$T/elsewhere/${uhash:0:12}/record.json" ]]'
rm -rf "$T/proj/.claude"
(cd "$T/proj" && bash "$P" --expect " " --root "$T/u" mine.md >/dev/null 2>&1); rc=$?
ok "empty statement refused for a user path, no record" '[[ $rc -eq 1 && ! -e "$T/proj/.claude" ]]'
(cd "$T/proj" && bash "$P" --expect "x" --root "$T/u" nope.md >/dev/null 2>&1); rc=$?
ok "nonexistent path: exit 1, no record" '[[ $rc -eq 1 && ! -e "$T/proj/.claude" ]]'
printf 'moved text\n' > "$T/u/orchestration/prompts/dashboard-x.md"
for spelled in "$T/u/orchestration/prompts/task-drafting-mode.md" "$T/u/orchestration/lib/../prompts/task-drafting-mode.md" "$T/u/orchestration/prompts/dashboard-x.md"; do
    (cd "$T/proj" && bash "$P" --expect "x" --root "$T/u" "$spelled" >/dev/null 2>"$T/err"); rc=$?
    ok "covered file refused (${spelled#"$T/u/"}): exit 1, says run with no path, no record" '[[ $rc -eq 1 && "$(cat "$T/err")" == *"no path"* && ! -e "$T/proj/.claude" && ! -e "$T/u/bench/predictions" ]]'
done

echo "Results: $pass passed, $fail failed"; [[ $fail -eq 0 ]]
