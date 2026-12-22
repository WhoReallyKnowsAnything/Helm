#!/bin/bash
# bench/lib/prediction-check.sh [--root DIR] [--records DIR]
# PRED-04: Helm's covered prompts may only change with a prediction record that pins their hash and a
# valid paired bench result beside it. DIR defaults to the repository root, records to <DIR>/bench/predictions.
# Reads file bytes only and runs no git command (D-06), so a shallow CI checkout and a plain folder agree.
# Records of kind "user" (or any kind but "helm") are ignored: they neither satisfy the rule nor break it (D-11).
# stdout: FAIL lines, or one "ok:" line. Exit 0 pass, 1 any FAIL, 2 the covered set cannot be hashed.
here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../.."; records=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || { echo "prediction-check: --root needs a value" >&2; exit 2; }; root="$2"; shift 2 ;;
    --records) [ $# -ge 2 ] || { echo "prediction-check: --records needs a value" >&2; exit 2; }; records="$2"; shift 2 ;;
    *) echo "usage: prediction-check.sh [--root DIR] [--records DIR]" >&2; exit 2 ;;
  esac
done
records="${records:-$root/bench/predictions}"
bad=0
fail() { echo "FAIL: $1"; bad=1; }

ERR="$(mktemp)"; trap 'rm -f "$ERR"' EXIT
hashout="$(bash "$here/prompt-hash.sh" --root "$root" 2>"$ERR")" || { cat "$ERR" >&2; exit 2; }
cur="$(printf '%s' "$hashout" | jq -r .promptHash)"

helm=""
for rec in "$records"/*/record.json; do
  [ -e "$rec" ] || continue
  kind="$(jq -r 'if type=="object" then (.kind // "") else error("x") end' "$rec" 2>/dev/null)" || { fail "$rec: unreadable record"; continue; }
  [ "$kind" = helm ] && helm="$helm$rec
"
done

match=""
while IFS= read -r rec; do
  [ -n "$rec" ] && [ "$(jq -r '.promptHash // empty' "$rec")" = "$cur" ] && { match="$rec"; break; }
done <<EOF
$helm
EOF

if [ -z "$match" ]; then
  seen=0
  n="$(printf '%s' "$hashout" | jq '.parts|length')"; i=0
  while [ "$i" -lt "$n" ]; do
    name="$(printf '%s' "$hashout" | jq -r ".parts[$i].name")"
    sha="$(printf '%s' "$hashout" | jq -r ".parts[$i].sha256")"
    covered=0
    while IFS= read -r rec; do
      [ -n "$rec" ] && jq -e --arg n "$name" --arg s "$sha" 'try (.parts|any(.[]; .name==$n and .sha256==$s)) catch false' "$rec" >/dev/null 2>&1 && { covered=1; break; }
    done <<EOF
$helm
EOF
    if [ $covered -eq 0 ]; then
      fail "$(printf '%s' "$hashout" | jq -r ".parts[$i].files|join(\",\")") changed with no prediction record"; seen=1
    fi
    i=$((i+1))
  done
  [ $seen -eq 1 ] || fail "the covered prompt set has no prediction record for hash ${cur:0:12}"
  exit 1
fi

dir="$(dirname "$match")"
count="$(jq 'try (.outcomes|length) catch 0' "$match")"
if [ "$count" -eq 0 ]; then
  fail "$match: no paired bench result"
else
  k=0
  while [ "$k" -lt "$count" ]; do
    n=$((k+1))
    bf="$(jq -r ".outcomes[$k].baseFile // empty" "$match")"
    cf="$(jq -r ".outcomes[$k].changeFile // empty" "$match")"
    case "$bf$cf" in */*) bf=""; cf="" ;; esac
    if [ -z "$bf" ] || [ -z "$cf" ] || [ ! -f "$dir/$bf" ] || [ ! -f "$dir/$cf" ]; then
      fail "$match: outcome $n: result file missing"
    else
      problems="$(bash "$here/pair.sh" "$cur" "$dir/$bf" "$dir/$cf")"
      while IFS= read -r line; do
        [ -n "$line" ] && fail "$match: outcome $n: $line"
      done <<EOF
$problems
EOF
    fi
    k=$((k+1))
  done
fi

[ $bad -eq 0 ] || exit 1
echo "ok: prompt hash ${cur:0:12} has a prediction record with a paired bench result"
