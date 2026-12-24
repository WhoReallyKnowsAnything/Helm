#!/usr/bin/env bash
# Hygiene scan over bench/ (the eval bench). Claude-free. Bash 3.2 safe.
#   1. no path under bench/ is .git, .claude or *.log (they are git-ignored, so find, not git, sees them)
#   2. no file under bench/ matches a scripts/export-rules/deny-list.txt class
#   3. no bench script prices anything (no price table, no rate-times-tokens): the bench reads cost
#      from the shared out-log reader. Adding up or subtracting reader-supplied cost is allowed and not scanned.
#   4. bench/tasks.txt lists exactly the folders under bench/tasks/, each once
# The scan is proved not vacuous: it must report every offender planted in a temp tree.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
RULES="$ROOT/scripts/export-rules/deny-list.txt"
# The public export leaves out both the deny-list and export-public.sh. Only there is the deny-list scan skipped; in the dev repo a missing list stays an error.
DENY=1
if [[ ! -e "$RULES" && ! -e "$ROOT/scripts/export-public.sh" ]]; then DENY=0 RULES=/dev/null; fi
PASS=0 FAIL=0
pass() { echo "PASS: $1"; PASS=$((PASS + 1)); }
fail() { echo "FAIL: $1"; FAIL=$((FAIL + 1)); }

# Deny-list rules, parsed as scripts/export-public.sh does: parallel arrays of class, regex, allow regex.
RCLS=(); RRE=(); ALLOW_RE=(); ALLOWS=()
while read -r cls re; do
  [[ -z "$cls" || "$cls" == \#* ]] && continue
  if [[ "$cls" == allow ]]; then ALLOWS+=("${re%% *}"$'\t'"${re#* }"); continue; fi
  RCLS+=("$cls"); RRE+=("$re"); ALLOW_RE+=("")
done < "$RULES"
for a in ${ALLOWS[@]+"${ALLOWS[@]}"}; do
  for i in "${!RCLS[@]}"; do [[ "${RCLS[$i]}" == "${a%%$'\t'*}" ]] && ALLOW_RE[$i]="${a#*$'\t'}"; done
done
[[ $DENY -eq 0 || ${#RCLS[@]} -gt 0 ]] || { echo "no deny-list rules read from $RULES" >&2; exit 2; }

PRICE_RE='price[-_ ]?table|per[- ]million|usd_per|cacheRead|cacheWrite|inputTokens|outputTokens|1e6|1000000'
SCRIPT_RE='^bench/[^/]*\.(sh|js)$'

# scan_bench ROOT < file-list: the list holds ROOT-relative paths. Prints "<kind> <detail>" per offender.
scan_bench() {
  local root="$1" f i m p listed dirs
  while IFS= read -r f; do
    [[ -f "$root/$f" ]] || continue
    for i in "${!RCLS[@]}"; do
      while IFS= read -r m; do
        if [[ -n "${ALLOW_RE[$i]}" ]] && printf '%s\n' "$m" | LC_ALL=C grep -qE -e "^(${ALLOW_RE[$i]})\$"; then continue; fi
        echo "deny-list:${RCLS[$i]} $f"; break
      done < <(LC_ALL=C grep -aEo -e "${RRE[$i]}" "$root/$f" 2>/dev/null)
    done
    if [[ "$f" =~ $SCRIPT_RE || "$f" == bench/lib/* ]]; then
      LC_ALL=C grep -aqiE -e "$PRICE_RE" "$root/$f" && echo "pricing $f"
    fi
  done
  while IFS= read -r p; do echo "forbidden-path ${p#"$root"/}"; done < <(find "$root/bench" \( -name .git -o -name .claude -o -name '*.log' \) -print)
  if [[ -f "$root/bench/tasks.txt" ]]; then
    listed="$(grep -vE '^[[:space:]]*(#|$)' "$root/bench/tasks.txt" | sort)"
    dirs="$(find "$root/bench/tasks" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sed 's|.*/||' | sort)"
    [[ "$listed" == "$dirs" ]] || echo "tasks-list bench/tasks.txt does not list each bench/tasks folder exactly once"
  else
    echo "tasks-list bench/tasks.txt is missing"
  fi
}

# --- the real bench: tracked and not-yet-committed files ---
OUT="$(git -C "$ROOT" ls-files -co --exclude-standard bench | scan_bench "$ROOT")"
check() { # kind label
  local hits
  hits="$(printf '%s\n' "$OUT" | grep -E "^$1" || true)"
  if [[ -z "$hits" ]]; then pass "$2"; else fail "$2"; printf '%s\n' "$hits" | sed 's/^/  /'; fi
}
check 'forbidden-path ' "no .git, .claude or *.log path under bench/"
if (( DENY )); then check 'deny-list:' "no file under bench/ matches the export deny-list"
else echo "SKIP: deny-list scan (public copy: scripts/export-rules/ is not exported)"; fi
check 'pricing ' "no bench script holds a price table or prices tokens"
check 'tasks-list ' "bench/tasks.txt lists exactly the folders under bench/tasks/, each once"

# --- the scan is not vacuous: every planted offender must be reported ---
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bench/.claude" "$T/bench/lib" "$T/bench/tasks/a" "$T/bench/tasks/b"
printf 'a\na\n' > "$T/bench/tasks.txt"                    # lists a twice and never lists b
printf 'path %s%s\n' '/Us' 'ers/zed' > "$T/bench/leak.txt" # a home path, spelled in halves so this file holds none
printf '# the price table\n' > "$T/bench/lib/cost.sh"
: > "$T/bench/.claude/x"; : > "$T/bench/run.log"
PLANTED="$(cd "$T" && find bench -type f | scan_bench "$T")"
DENY_WANT=(); (( DENY )) && DENY_WANT=('deny-list:home-path bench/leak.txt')
missing=""
for want in ${DENY_WANT[@]+"${DENY_WANT[@]}"} 'pricing bench/lib/cost.sh' 'forbidden-path bench/.claude' \
            'forbidden-path bench/run.log' 'tasks-list '; do
  printf '%s\n' "$PLANTED" | grep -qF -e "$want" || missing="$missing [$want]"
done
if [[ -z "$missing" ]]; then pass "scan reports every planted offender"; else fail "scan missed:$missing (got: $PLANTED)"; fi

echo "$PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
