#!/usr/bin/env bash
# Read ops/dispatch.env (or, since phase 6, ops/factory-settings.md) as merged on the Factory's remote default branch
# (OPS-238): the only copy that went through a PR and review. ONE helper for merge-gate.sh, auto-approve.sh and the
# settings read, so the read cannot drift between them.
# Usage: settings-main.sh <root> [file]   (root = the main checkout the calling script lives in)
#   file: ops/dispatch.env (the default) or ops/factory-settings.md. Any other name, an empty one or a third argument is
#   STATE=unreadable with no call to GitHub: the file name goes into an API path, so it is an allowlist, never a pattern.
# Output: first line STATE=<state>; for ok, the remote copy follows.
#   ok          the local checkout is clean (below) and the remote copy was read and verified
#   dirty       local tamper alarm (OPS-192): the working copy differs from the local HEAD, is unreadable, or exists
#               while HEAD has none. No value is ever read from the local copy; this only holds.
#   unreadable  not a git checkout, no commit, the HEAD entry is not a file; or the remote copy cannot be read:
#               unreachable, missing (404), not a file, no base64 content, or content whose git blob sha or size does
#               not match what GitHub reports for it
# The values: `gh api --hostname github.com repos/saltylvn/the-factory/contents/<file>?ref=refs/heads/main`.
# The ref is the full branch ref, never the short name `main`, which a pushed tag `main` could shadow (tags are outside
# branch protection). The repo, ref and host are fixed here, never taken from the environment, a local file or git config, so no local commit, branch,
# detached HEAD, amend, replace ref or remote URL can change what the gate reads.
# Local hardening (OPS-192): the git read runs under `env -i` without system or global config and with
# --no-replace-objects, so a `git replace` ref, GIT_CONFIG_* or GIT_DIR cannot forge what HEAD appears to hold.
set -uo pipefail
root="${1:-}"; f=ops/dispatch.env; [ $# -lt 2 ] || f="$2"
REMOTE_REPO=saltylvn/the-factory; REMOTE_REF=refs/heads/main; REMOTE_HOST=github.com
out() { echo "STATE=$1"; exit 0; }
[ $# -le 2 ] || out unreadable
case "$f" in ops/dispatch.env|ops/factory-settings.md) ;; *) out unreadable ;; esac
[ -n "$root" ] && [ -d "$root" ] || out unreadable

# 1. Local tamper alarm (OPS-192): the working copy must match the local HEAD.
g() { env -i PATH="$PATH" HOME="${HOME:-/nonexistent}" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
  git --no-replace-objects -C "$root" "$@"; }
g rev-parse --verify -q 'HEAD^{commit}' >/dev/null 2>&1 || out unreadable
type="$(g cat-file -t "HEAD:./$f" 2>/dev/null || true)"
w="$({ cat "$root/$f" 2>/dev/null && echo x; } || true)"      # the trailing "x" keeps final newlines
if [ -z "$type" ]; then
  [ -z "$w" ] || out dirty
else
  [ "$type" = blob ] || out unreadable
  h="$(g show "HEAD:./$f" 2>/dev/null; echo x)"
  [ "$w" = "$h" ] || out dirty
fi

# 2. The values: the copy merged on the remote default branch, verified against its own blob sha and size.
j="$(gh api --hostname "$REMOTE_HOST" "repos/$REMOTE_REPO/contents/$f?ref=$REMOTE_REF" 2>/dev/null)" || out unreadable
jq -e --arg p "$f" 'type == "object" and .type == "file" and .path == $p and .encoding == "base64"
  and (.content | type) == "string" and (.sha | type) == "string" and (.sha | test("^[0-9a-f]{40}$"))
  and (.size | type) == "number"' >/dev/null 2>&1 <<<"$j" || out unreadable
sha="$(jq -r .sha <<<"$j")"; size="$(jq -r .size <<<"$j")"
c="$(jq -r .content <<<"$j" | tr -d '\n\r' | base64 -d 2>/dev/null && echo x)" || out unreadable
[ "${c: -1}" = x ] || out unreadable
c="${c%x}"
n="$(printf '%s' "$c" | wc -c | tr -d ' ')"
hs="$(printf '%s' "$c" | env -i PATH="$PATH" git hash-object --stdin 2>/dev/null)" || out unreadable
[ "$hs" = "$sha" ] && [ "$n" = "$size" ] || out unreadable
echo STATE=ok; printf '%s' "$c"
