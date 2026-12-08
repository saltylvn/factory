#!/usr/bin/env bash
# Breacher's only way to open a PR: `gh pr create` as the agent GitHub App (agent-token.sh),
# never the Commander's gh login. Extra arguments go to `gh pr create` unchanged.
# Usage: breach-pr.sh <owner/repo> [gh pr create flags...]
# Exit: 2 bad input or BASH_ENV/ENV set · 3 kill switch on · 8 agent token missing · otherwise gh's exit code
set -euo pipefail

root="${FACTORY_ROOT:-$HOME/Builder}"
# OPS-100: BASH_ENV / ENV run caller code inside this script, so refuse them (the token script checks too).
[[ -z "${BASH_ENV:-}" && -z "${ENV:-}" ]] || { echo "BASH_ENV or ENV is set: refusing to open a PR" >&2; exit 2; }
repo="${1:-}"
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { echo "usage: breach-pr.sh <owner/repo> [gh pr create flags...]" >&2; exit 2; }
shift

bash "$root/skills/kill-switch/scripts/kill-switch.sh" check || exit 3

token="$(bash "$root/skills/breach/scripts/agent-token.sh" "$repo")" || token=""
[[ -n "$token" ]] || { echo "agent token missing: refusing to open a PR" >&2; exit 8; }

# GH_TOKEN wins over the stored gh login; GITHUB_TOKEN is dropped so nothing else is in play.
env -u GITHUB_TOKEN -u GH_ENTERPRISE_TOKEN GH_TOKEN="$token" GH_PROMPT_DISABLED=1 \
  gh pr create --repo "$repo" "$@"
