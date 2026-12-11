#!/usr/bin/env bash
# Breacher pre-flight: resolve a queue project (the ticket's project: label, a row of ops/projects.tsv) to its repo and
# create an isolated worktree on a new branch (SKILL.md Step 3 names it saltylvn/gh-<n>-<slug> for ticket GH-<n>).
# Usage: breach-prepare.sh <project> <branch> [--reenter]
#   --reenter (fix mode): the branch and its worktree already exist; re-enter it instead of creating one.
# Prints KEY=value facts (REPO, GITHUB, DEFAULT_BRANCH, WORKTREE, CHECK, PR_MODE, UI_CHECK; UI_CHECK=- means no UI check).
# The worktree commits as the agent App. Its own git config (--worktree, never --global or the main
# checkout's) gets user.name/user.email from ops/dispatch.env (agent-identity.sh) and commit.gpgsign=false, so agent
# commits are never signed with the Commander's key. Set on every run, including --reenter.
# Exit: 2 bad input/unknown project · 3 kill switch on · 4 repo not a checkout · 5 branch exists (or, with --reenter,
#       no worktree to re-enter) · 6 repo busy (lock timeout) · 7 agent identity config missing, bad or uncommitted
# Parallel dispatch: fetch, the branch check and worktree add run under a per-repo lock, a directory
# (mkdir is atomic; no flock on macOS) in the repo's git dir holding the owner's pid. A lock whose owner is
# dead is stale and broken once, under a $lock.break guard; a live one is waited on for up to BREACH_LOCK_TIMEOUT seconds (default 120).
set -euo pipefail

root="${FACTORY_ROOT:-$HOME/Builder}"
registry="$root/ops/projects.tsv"
project="${1:-}"; branch="${2:-}"; mode="${3:-}"
[[ -n "$project" && -n "$branch" && $# -le 3 && ( -z "$mode" || "$mode" == --reenter ) ]] \
  || { echo "usage: breach-prepare.sh <project> <branch> [--reenter]" >&2; exit 2; }

bash "$root/skills/kill-switch/scripts/kill-switch.sh" check || exit 3
ident="$(bash "$root/skills/breach/scripts/agent-identity.sh" "$root")" || exit 7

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

lock_timeout="${BREACH_LOCK_TIMEOUT:-120}"
[[ "$lock_timeout" =~ ^[0-9]+$ ]] || { echo "BREACH_LOCK_TIMEOUT must be whole seconds: $lock_timeout" >&2; exit 2; }
lock="$(cd "$repo" && cd "$(git rev-parse --git-common-dir)" && pwd -P)/factory-prepare.lock"
# One cleanup trap releases only what this process holds, and only in the main shell: a subshell
# (e.g. a command substitution) that runs the EXIT trap must never remove a lock or guard (seen on Linux CI).
own_lock=0; own_guard=0
release() {
  [[ "${BASHPID:-$$}" == "$$" ]] || return 0   # bash 3.2 has no BASHPID
  if (( own_guard )); then rmdir "$lock.break" 2>/dev/null || true; own_guard=0; fi
  if (( own_lock )); then rm -rf "$lock"; own_lock=0; fi
}
trap release EXIT
trap 'exit 130' INT TERM
# Break a stale lock at most once: only the waiter that wins the $lock.break guard may
# break it, and only if the lock still holds the dead pid it saw. A newer lock (another pid, or no pid yet)
# is left alone. The lock is renamed away atomically before it is removed.
break_stale() { # <dead pid>
  local now
  mkdir "$lock.break" 2>/dev/null || return 0
  own_guard=1
  now="$(cat "$lock/pid" 2>/dev/null || true)"
  if [[ "$now" == "$1" ]] && mv "$lock" "$lock.stale.$$" 2>/dev/null; then
    echo "breaking stale lock (pid $1 gone): $lock" >&2
    rm -rf "$lock.stale.$$"
  fi
  # The guard only narrows the race; the atomic mv plus the pid recheck above are what make breaking safe.
  # A guard that is already gone must not fail the prepare (seen on Linux CI: rmdir ENOENT).
  own_guard=0; rmdir "$lock.break" 2>/dev/null || true
}
waited=0
until mkdir "$lock" 2>/dev/null; do
  holder="$(cat "$lock/pid" 2>/dev/null || true)"
  if [[ "$holder" =~ ^[0-9]+$ ]] && ! kill -0 "$holder" 2>/dev/null; then
    break_stale "$holder"
    [[ -e "$lock" ]] || continue
  fi
  if (( waited >= lock_timeout )); then
    echo "repo busy: another prepare has held $lock for over ${lock_timeout}s (owner pid ${holder:-unknown}); retry, or remove it if no prepare is running" >&2
    exit 6
  fi
  sleep 1; waited=$((waited + 1))
done
own_lock=1
echo "$$" > "$lock/pid"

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

# Agent identity, worktree-local. extensions.worktreeConfig only switches on per-worktree config files;
# it sets no identity, so the main checkout and other worktrees keep the Commander's.
[[ "$(git -C "$repo" config --bool extensions.worktreeConfig 2>/dev/null)" == true ]] \
  || git -C "$repo" config extensions.worktreeConfig true
git -C "$worktree" config --worktree user.name "$(sed -n 's/^NAME=//p' <<<"$ident")"
git -C "$worktree" config --worktree user.email "$(sed -n 's/^EMAIL=//p' <<<"$ident")"
git -C "$worktree" config --worktree commit.gpgsign false
release; trap - EXIT INT TERM

printf 'REPO=%s\nGITHUB=%s\nDEFAULT_BRANCH=%s\nWORKTREE=%s\nCHECK=%s\nPR_MODE=%s\nUI_CHECK=%s\n' \
  "$repo" "$github" "$default" "$worktree" "$check" "${pr_mode:-ready}" "${ui_check:--}"
