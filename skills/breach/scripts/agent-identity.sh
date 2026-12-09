#!/usr/bin/env bash
# The agent App's git identity and its cutoff date (OPS-167), from ops/dispatch.env as committed at the main
# checkout's HEAD (settings-head.sh, OPS-192), so an uncommitted edit on disk cannot change who agents commit as.
# Usage: agent-identity.sh <root>      (root = the main checkout, FACTORY_ROOT)
# Output: NAME=<user.name> EMAIL=<user.email> SINCE=<YYYY-MM-DD>, one per line.
# Exit: 0 ok · 6 settings not readable at HEAD, dirty on disk, or a value missing or malformed (fails closed)
set -euo pipefail
root="${1:-}"
die() { echo "agent identity: $*" >&2; exit 6; }
[[ -n "$root" && -d "$root" ]] || die "usage: agent-identity.sh <root>"
cfg="$(bash "$root/skills/dispatch/scripts/settings-head.sh" "$root")" || die "cannot read ops/dispatch.env"
[[ "$(head -1 <<<"$cfg")" == "STATE=ok" ]] \
  || die "ops/dispatch.env is $(head -1 <<<"$cfg" | sed 's/^STATE=//') (commit it in the main checkout first)"
# Read KEY=VALUE only; never source the file. The last line for a key wins.
val() { { tail -n +2 <<<"$cfg" | grep -E "^$1=" || true; } | tail -1 | cut -d= -f2-; }
name="$(val AGENT_GIT_NAME)"; email="$(val AGENT_GIT_EMAIL)"; since="$(val AGENT_AUTHOR_SINCE)"
[[ "$name" =~ ^[A-Za-z0-9-]+\[bot\]$ ]] || die "AGENT_GIT_NAME missing or bad"
[[ "$email" =~ ^[0-9]+\+[A-Za-z0-9-]+\[bot\]@users\.noreply\.github\.com$ ]] || die "AGENT_GIT_EMAIL missing or bad"
[[ "$since" =~ ^20[0-9]{2}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$ ]] || die "AGENT_AUTHOR_SINCE missing or bad"
printf 'NAME=%s\nEMAIL=%s\nSINCE=%s\n' "$name" "$email" "$since"
