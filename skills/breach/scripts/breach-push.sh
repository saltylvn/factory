#!/usr/bin/env bash
# Breacher's only way to push: the current feature branch, no force, clean tree, never the default branch,
# and only as the agent GitHub App (agent-token.sh), never the Commander's gh/git credentials.
# Usage: breach-push.sh <worktree> [owner/repo]   (owner/repo defaults to origin's github.com path)
# Exit: 2 bad input or a start-up variable set · 3 kill switch on · 6 protected or detached branch · 7 uncommitted changes
#       8 agent token missing · 9 origin's effective push URL is not https://github.com/<owner/repo>(.git) for the token's repo
# OPS-100: start-up variables from the environment run caller code here (BASH_ENV, ENV) or trace it (SHELLOPTS,
# BASHOPTS, PS4). A PS4 payload has already run once by this first line, so this only stops the script;
# the token script's check of this process's start-up environment is the real control.
for v in BASH_ENV ENV SHELLOPTS BASHOPTS PS4; do
  [[ ! "$(declare -p "$v" 2>/dev/null)" =~ ^declare\ -[a-zA-Z-]*x ]] || { echo "$v is set: refusing to push" >&2; exit 2; }
done
set -euo pipefail

root="${FACTORY_ROOT:-$HOME/Builder}"
wt="${1:-}"; [[ -d "$wt" ]] || { echo "usage: breach-push.sh <worktree> [owner/repo]" >&2; exit 2; }

bash "$root/skills/kill-switch/scripts/kill-switch.sh" check || exit 3

branch="$(git -C "$wt" branch --show-current)"
[[ -n "$branch" ]] || { echo "detached HEAD: refusing to push" >&2; exit 6; }
default="$(git -C "$wt" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##')"
case "$branch" in main|master|develop|trunk|"$default") echo "refusing to push protected branch: $branch" >&2; exit 6 ;; esac

[[ -z "$(git -C "$wt" status --porcelain)" ]] || { echo "uncommitted changes in $wt: commit or discard first" >&2; exit 7; }

# The effective upload URL (after insteadOf/pushInsteadOf and any pushurl) must be plain HTTPS to
# github.com for the one repo the token is minted for. Anything else (SSH, another host, another repo)
# could authenticate with the Commander's key or leak the token, so refuse before minting it.
url="$(git -C "$wt" remote get-url --push origin 2>/dev/null || true)"
re='^https://github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)$'
url_repo=""; [[ "$url" =~ $re ]] && url_repo="${BASH_REMATCH[1]%.git}"
repo="${2:-$url_repo}"
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { echo "usage: breach-push.sh <worktree> [owner/repo]" >&2; exit 2; }
[[ -n "$url_repo" && "$url_repo" == "$repo" ]] || {
  echo "origin push URL is not https://github.com/$repo: refusing to push" >&2; exit 9; }

token="$(bash "$root/skills/breach/scripts/agent-token.sh" "$repo")" || token=""
[[ -n "$token" ]] || { echo "agent token missing: refusing to push" >&2; exit 8; }

# The token reaches git only through the environment of this one command, read by a throwaway
# askpass script. Never in the remote URL, git config or argv. Every credential helper is cleared,
# so git cannot fall back to the Commander's login. SSH transports are disabled and GIT_SSH*
# unset for this command, so no rewrite can reach the Commander's SSH key either.
askdir="$(mktemp -d)"; trap 'rm -rf "$askdir"' EXIT
cat > "$askdir/askpass" <<'EOF'
#!/bin/sh
case "$1" in Username*) echo x-access-token ;; *) printf '%s\n' "$FACTORY_AGENT_TOKEN" ;; esac
EOF
chmod 700 "$askdir/askpass"

env -u GIT_SSH_COMMAND -u GIT_SSH FACTORY_AGENT_TOKEN="$token" GIT_ASKPASS="$askdir/askpass" GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never \
  git -C "$wt" -c credential.helper= -c credential.https://github.com.helper= -c core.askPass="$askdir/askpass" \
  -c protocol.ssh.allow=never -c protocol.git.allow=never -c protocol.ext.allow=never \
  push -q -u origin "$branch"
echo "pushed $branch as the agent app"
