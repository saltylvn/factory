#!/usr/bin/env bash
# Breacher pre-flight: resolve a Linear project to its repo and create an isolated worktree on a new branch.
# Usage: breach-prepare.sh <linear-project> <branch>
# Prints KEY=value facts (REPO, GITHUB, DEFAULT_BRANCH, WORKTREE, CHECK, PR_MODE, UI_CHECK; UI_CHECK=- means no UI check).
# Exit: 2 bad input/unknown project · 3 kill switch on · 4 repo not a checkout · 5 branch exists
set -euo pipefail

root="${FACTORY_ROOT:-$HOME/Builder}"
registry="$root/ops/projects.tsv"
project="${1:-}"; branch="${2:-}"
[[ -n "$project" && -n "$branch" ]] || { echo "usage: breach-prepare.sh <linear-project> <branch>" >&2; exit 2; }

bash "$root/skills/kill-switch/scripts/kill-switch.sh" check || exit 3

[[ "$branch" =~ ^[A-Za-z0-9._/-]+$ && "$branch" != */ && "$branch" != -* && "$branch" != *..* ]] \
  || { echo "unsafe branch name: $branch" >&2; exit 2; }
case "$branch" in main|master|develop|trunk) echo "refusing protected branch name: $branch" >&2; exit 2 ;; esac

row="$(grep -v '^#' "$registry" | awk -F'\t' -v p="$project" 'tolower($1)==tolower(p)' | head -1)"
[[ -n "$row" ]] || { echo "project not in registry ($registry): $project" >&2; exit 2; }
IFS=$'\t' read -r _ github local_path check pr_mode ui_check <<<"$row"

repo="$root/$local_path"; [[ "$local_path" == "." ]] && repo="$root"
if ! git -C "$repo" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
   || [[ "$(git -C "$repo" rev-parse --show-toplevel)" != "$(cd "$repo" && pwd -P)" ]]; then
  echo "not a git checkout: $repo (clone $github there first)" >&2; exit 4
fi

git -C "$repo" fetch -q origin
default="$(git -C "$repo" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##')"
[[ -n "$default" ]] || default=main
[[ "$branch" != "$default" ]] || { echo "refusing the default branch: $branch" >&2; exit 2; }

if git -C "$repo" rev-parse -q --verify "refs/heads/$branch" >/dev/null \
   || git -C "$repo" rev-parse -q --verify "refs/remotes/origin/$branch" >/dev/null; then
  echo "branch already exists: $branch (resume or clean it up; ask the Commander)" >&2; exit 5
fi

worktree="$root/_worktrees/$(basename "$(cd "$repo" && pwd -P)")/${branch//\//__}"
mkdir -p "$(dirname "$worktree")"
git -C "$repo" worktree add -q -b "$branch" "$worktree" "origin/$default"

printf 'REPO=%s\nGITHUB=%s\nDEFAULT_BRANCH=%s\nWORKTREE=%s\nCHECK=%s\nPR_MODE=%s\nUI_CHECK=%s\n' \
  "$repo" "$github" "$default" "$worktree" "$check" "${pr_mode:-ready}" "${ui_check:--}"
