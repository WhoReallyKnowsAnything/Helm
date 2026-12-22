#!/bin/bash
# bench/lib/fixture.sh <task-dir> <destination>
# Builds one task's fixture project: copies <task-dir>/fixture/ into a new
# destination, makes it a git repo on `main` with one pinned commit, and prints
# the commit SHA. Author, committer and date are pinned, so one task always
# gives one SHA. Refuses an existing destination (never builds into leftovers)
# and a fixture holding a .git, .claude or *.log path.

set -u

if [[ $# -ne 2 ]]; then
  echo "usage: fixture.sh <task-dir> <destination>" >&2
  exit 2
fi
task="$1"
dest="$2"
src="$task/fixture"

if [[ ! -d "$src" ]]; then
  echo "fixture.sh: no fixture folder: $src" >&2
  exit 1
fi
if [[ -e "$dest" ]]; then
  echo "fixture.sh: destination already exists: $dest" >&2
  exit 1
fi
banned="$(find "$src" \( -name .git -o -name .claude -o -name '*.log' \) -print | head -1)"
if [[ -n "$banned" ]]; then
  echo "fixture.sh: refused, fixture holds a forbidden path: $banned" >&2
  exit 1
fi

mkdir -p "$dest" || exit 1
cp -R "$src"/. "$dest"/ || exit 1

export GIT_AUTHOR_NAME=bench GIT_AUTHOR_EMAIL=bench@example.invalid
export GIT_COMMITTER_NAME=bench GIT_COMMITTER_EMAIL=bench@example.invalid
export GIT_AUTHOR_DATE='2026-01-01T00:00:00+0000' GIT_COMMITTER_DATE='2026-01-01T00:00:00+0000'

cd "$dest" || exit 1
git init -q --template= -b main >/dev/null || exit 1
git add -A || exit 1
git -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q -m fixture >/dev/null || exit 1
git rev-parse HEAD
