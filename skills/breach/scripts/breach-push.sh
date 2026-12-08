#!/usr/bin/env bash
# Breacher's only way to push: the current feature branch, no force, clean tree, never the default branch.
# Usage: breach-push.sh <worktree>
# Exit: 2 bad input · 3 kill switch on · 6 protected or detached branch · 7 uncommitted changes
set -euo pipefail

root="${FACTORY_ROOT:-$HOME/Builder}"
wt="${1:-}"; [[ -d "$wt" ]] || { echo "usage: breach-push.sh <worktree>" >&2; exit 2; }

bash "$root/skills/kill-switch/scripts/kill-switch.sh" check || exit 3

branch="$(git -C "$wt" branch --show-current)"
[[ -n "$branch" ]] || { echo "detached HEAD: refusing to push" >&2; exit 6; }
default="$(git -C "$wt" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##')"
case "$branch" in main|master|develop|trunk|"$default") echo "refusing to push protected branch: $branch" >&2; exit 6 ;; esac

[[ -z "$(git -C "$wt" status --porcelain)" ]] || { echo "uncommitted changes in $wt: commit or discard first" >&2; exit 7; }

git -C "$wt" push -q -u origin "$branch"
echo "pushed $branch"
