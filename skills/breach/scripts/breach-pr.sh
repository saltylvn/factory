#!/usr/bin/env bash
# Breacher's only way to open a PR: `gh pr create` as the agent GitHub App (agent-token.sh),
# never the Commander's gh login. Extra arguments go to `gh pr create` unchanged.
# Usage: breach-pr.sh <owner/repo> [gh pr create flags...]
# Exit: 2 bad input or a start-up variable set · 3 kill switch on · 8 agent token missing · otherwise gh's exit code
# OPS-100: start-up variables from the environment run caller code here (BASH_ENV, ENV) or trace it (SHELLOPTS,
# BASHOPTS, PS4). A PS4 payload has already run once by this first line, so this only stops the script;
# the token script's check of this process's start-up environment is the real control.
for v in BASH_ENV ENV SHELLOPTS BASHOPTS PS4; do
  [[ ! "$(declare -p "$v" 2>/dev/null)" =~ ^declare\ -[a-zA-Z-]*x ]] || { echo "$v is set: refusing to open a PR" >&2; exit 2; }
done
set -euo pipefail

root="${FACTORY_ROOT:-$HOME/Builder}"
repo="${1:-}"
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { echo "usage: breach-pr.sh <owner/repo> [gh pr create flags...]" >&2; exit 2; }
shift

bash "$root/skills/kill-switch/scripts/kill-switch.sh" check || exit 3

token="$(bash "$root/skills/breach/scripts/agent-token.sh" "$repo")" || token=""
[[ -n "$token" ]] || { echo "agent token missing: refusing to open a PR" >&2; exit 8; }

# GH_TOKEN wins over the stored gh login; GITHUB_TOKEN is dropped so nothing else is in play.
# The token is set with the export builtin in a subshell that then becomes gh, so it is never an argument
# of any process (`env GH_TOKEN=... gh` would show it in the process list until env becomes gh; issue #123).
( unset GITHUB_TOKEN GH_ENTERPRISE_TOKEN
  export GH_TOKEN="$token" GH_PROMPT_DISABLED=1
  exec gh pr create --repo "$repo" "$@" )
