#!/usr/bin/env bash
# Breacher pre-flight: resolve a Linear project to its repo and create an isolated worktree on a new branch.
# Usage: breach-prepare.sh <linear-project> <branch> [--reenter]
#   --reenter (fix mode): the branch and its worktree already exist; re-enter it instead of creating one.
# Prints KEY=value facts (REPO, GITHUB, DEFAULT_BRANCH, WORKTREE, CHECK, PR_MODE, UI_CHECK; UI_CHECK=- means no UI check).
# OPS-167: the worktree commits as the agent App. Its own git config (--worktree, never --global or the main
# checkout's) gets user.name/user.email from ops/dispatch.env (agent-identity.sh) and commit.gpgsign=false, so agent
# commits are never signed with the Commander's key. Set on every run, including --reenter.
# Exit: 2 bad input/unknown project · 3 kill switch on · 4 repo not a checkout · 5 branch exists (or, with --reenter,
#       no worktree to re-enter) · 6 agent identity config missing, bad or uncommitted
set -euo pipefail

root="${FACTORY_ROOT:-$HOME/Builder}"
registry="$root/ops/projects.tsv"
project="${1:-}"; branch="${2:-}"; mode="${3:-}"
[[ -n "$project" && -n "$branch" && $# -le 3 && ( -z "$mode" || "$mode" == --reenter ) ]] \
  || { echo "usage: breach-prepare.sh <linear-project> <branch> [--reenter]" >&2; exit 2; }

bash "$root/skills/kill-switch/scripts/kill-switch.sh" check || exit 3
ident="$(bash "$root/skills/breach/scripts/agent-identity.sh" "$root")" || exit 6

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

worktree="$root/_worktrees/$(basename "$(cd "$repo" && pwd -P)")/${branch//\//__}"
if [[ "$mode" == --reenter ]]; then
  [[ -d "$worktree" && "$(git -C "$worktree" branch --show-current 2>/dev/null)" == "$branch" \
     && "$(git -C "$worktree" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" \
        == "$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir)" ]] \
    || { echo "no worktree to re-enter for $branch at $worktree (escalate)" >&2; exit 5; }
elif git -C "$repo" rev-parse -q --verify "refs/heads/$branch" >/dev/null \
   || git -C "$repo" rev-parse -q --verify "refs/remotes/origin/$branch" >/dev/null; then
  echo "branch already exists: $branch (resume or clean it up; ask the Commander)" >&2; exit 5
else
  mkdir -p "$(dirname "$worktree")"
  git -C "$repo" worktree add -q -b "$branch" "$worktree" "origin/$default"
fi

# Agent identity, worktree-local (OPS-167). extensions.worktreeConfig only switches on per-worktree config files;
# it sets no identity, so the main checkout and other worktrees keep the Commander's.
[[ "$(git -C "$repo" config --bool extensions.worktreeConfig 2>/dev/null)" == true ]] \
  || git -C "$repo" config extensions.worktreeConfig true
git -C "$worktree" config --worktree user.name "$(sed -n 's/^NAME=//p' <<<"$ident")"
git -C "$worktree" config --worktree user.email "$(sed -n 's/^EMAIL=//p' <<<"$ident")"
git -C "$worktree" config --worktree commit.gpgsign false

printf 'REPO=%s\nGITHUB=%s\nDEFAULT_BRANCH=%s\nWORKTREE=%s\nCHECK=%s\nPR_MODE=%s\nUI_CHECK=%s\n' \
  "$repo" "$github" "$default" "$worktree" "$check" "${pr_mode:-ready}" "${ui_check:--}"
