#!/usr/bin/env bash
# The agent App's git identity and its cutoff date (OPS-167), from ops/dispatch.env as committed at the main
# checkout's HEAD, so an uncommitted edit on disk cannot change who agents commit as.
# Usage: agent-identity.sh <root>      (root = the main checkout, FACTORY_ROOT)
# Output: NAME=<user.name> EMAIL=<user.email> SINCE=<YYYY-MM-DD>, one per line.
# Exit: 0 ok · 6 settings not readable at HEAD, dirty on disk, or a value missing or malformed (fails closed)
set -euo pipefail
root="${1:-}"
die() { echo "agent identity: $*" >&2; exit 6; }
[[ -n "$root" && -d "$root" ]] || die "usage: agent-identity.sh <root>"
# ops/dispatch.env as committed at the main checkout's HEAD, which must equal the copy on disk. The git read runs under
# `env -i` (no GIT_* from the caller), without system or global config and with --no-replace-objects, so a `git replace`
# ref, GIT_CONFIG_* or GIT_DIR cannot forge what HEAD holds. (The merge gate's settings read, settings-main.sh, goes to
# the remote main instead: that file decides merges. This one only names the commit identity, so the local HEAD is enough.)
f=ops/dispatch.env
g() { env -i PATH="$PATH" HOME="${HOME:-/nonexistent}" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git --no-replace-objects -C "$root" "$@"; }
state=unreadable; cfg=""
if g rev-parse --verify -q 'HEAD^{commit}' >/dev/null 2>&1 && [[ "$(g cat-file -t "HEAD:./$f" 2>/dev/null || true)" == blob ]]; then
  w="$({ cat "$root/$f" 2>/dev/null && echo x; } || true)"      # the trailing "x" keeps final newlines
  h="$(g show "HEAD:./$f" 2>/dev/null; echo x)"
  if [[ "$w" == "$h" ]]; then state=ok; cfg="${h%x}"; else state=dirty; fi
fi
[[ "$state" == ok ]] || die "ops/dispatch.env is $state (commit it in the main checkout first)"
# Read KEY=VALUE only; never source the file. The last line for a key wins.
val() { { grep -E "^$1=" <<<"$cfg" || true; } | tail -1 | cut -d= -f2-; }
name="$(val AGENT_GIT_NAME)"; email="$(val AGENT_GIT_EMAIL)"; since="$(val AGENT_AUTHOR_SINCE)"
[[ "$name" =~ ^[A-Za-z0-9-]+\[bot\]$ ]] || die "AGENT_GIT_NAME missing or bad"
[[ "$email" =~ ^[0-9]+\+[A-Za-z0-9-]+\[bot\]@users\.noreply\.github\.com$ ]] || die "AGENT_GIT_EMAIL missing or bad"
[[ "$since" =~ ^20[0-9]{2}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$ ]] || die "AGENT_AUTHOR_SINCE missing or bad"
printf 'NAME=%s\nEMAIL=%s\nSINCE=%s\n' "$name" "$email" "$since"
