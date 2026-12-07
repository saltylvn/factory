#!/usr/bin/env bash
# Breacher's only way to push: the current feature branch, no force, clean tree, never the default branch,
# and only as the agent GitHub App (agent-token.sh), never the Commander's gh/git credentials.
# Usage: breach-push.sh <worktree> [owner/repo]   (owner/repo defaults to origin's github.com path)
# Exit: 2 bad input · 3 stand down · 6 protected or detached branch · 7 uncommitted changes · 8 agent token missing
set -euo pipefail

root="${FACTORY_ROOT:-$HOME/Builder}"
wt="${1:-}"; [[ -d "$wt" ]] || { echo "usage: breach-push.sh <worktree> [owner/repo]" >&2; exit 2; }

bash "$root/skills/stand-down/scripts/stand-down.sh" check || exit 3

branch="$(git -C "$wt" branch --show-current)"
[[ -n "$branch" ]] || { echo "detached HEAD: refusing to push" >&2; exit 6; }
default="$(git -C "$wt" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##')"
case "$branch" in main|master|develop|trunk|"$default") echo "refusing to push protected branch: $branch" >&2; exit 6 ;; esac

[[ -z "$(git -C "$wt" status --porcelain)" ]] || { echo "uncommitted changes in $wt: commit or discard first" >&2; exit 7; }

repo="${2:-}"
if [[ -z "$repo" ]]; then
  url="$(git -C "$wt" remote get-url origin 2>/dev/null || true)"
  [[ "$url" =~ github\.com[:/]([^/]+/[^/]+)$ ]] && repo="${BASH_REMATCH[1]%.git}"
fi
[[ -n "$repo" ]] || { echo "cannot tell the GitHub repo of origin: pass owner/repo" >&2; exit 2; }

token="$(bash "$root/skills/breach/scripts/agent-token.sh" "$repo")" || token=""
[[ -n "$token" ]] || { echo "agent token missing: refusing to push" >&2; exit 8; }

# The token reaches git only through the environment of this one command, read by a throwaway
# askpass script. Never in the remote URL, git config or argv. Every credential helper is cleared,
# so git cannot fall back to the Commander's login.
askdir="$(mktemp -d)"; trap 'rm -rf "$askdir"' EXIT
cat > "$askdir/askpass" <<'EOF'
#!/bin/sh
case "$1" in Username*) echo x-access-token ;; *) printf '%s\n' "$FACTORY_AGENT_TOKEN" ;; esac
EOF
chmod 700 "$askdir/askpass"

FACTORY_AGENT_TOKEN="$token" GIT_ASKPASS="$askdir/askpass" GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never \
  git -C "$wt" -c credential.helper= -c credential.https://github.com.helper= -c core.askPass="$askdir/askpass" \
  push -q -u origin "$branch"
echo "pushed $branch as the agent app"
