#!/usr/bin/env bash
# Trust check shared by app-token.sh and linear-token.sh (OPS-236): is each named file byte-identical to the copy merged
# on the Factory's remote default branch? Only reviewed code may mint a Sentinel or Merger token.
# Usage: trust-check.sh <file>...      (absolute paths; each must sit under this script's own checkout)
# Exit: 0 every file is trusted · 10 anything else (fails closed: gh missing, network down, 404, odd JSON)
# How: the repo, host and ref are fixed here (never env, a local file or git config): `gh api --hostname github.com
#   repos/saltylvn/the-factory/contents/<path>?ref=refs/heads/main` (the full ref, so a pushed tag `main` cannot shadow it,
#   as in skills/dispatch/scripts/settings-main.sh). The local blob sha is `git hash-object --no-filters` run under
#   `env -i` with a fixed PATH, no system or global config and --no-replace-objects, so a GIT_* variable,
#   `git replace`, clean filter or forged local origin/main ref cannot change the answer, and a PATH shim is
#   neutralised for git and jq only (not gh). Local refs are never read.
#   A copy of the scripts anywhere else works only if it is byte-identical to main's, which is harmless.
# Also refused: a symlink, a path under _worktrees/, a path outside this checkout.
# Limit: gh itself is found on the PATH this script inherits (as in settings-main.sh); jq and git come from fixed system
#   dirs. app-token.sh and linear-token.sh (OPS-244) set a fixed PATH and scrub GH_*/proxy/SSL_* variables before calling
#   this, unless FACTORY_TESTING=1; run directly, this script trusts the caller's PATH for gh.
set -uo pipefail
REMOTE_REPO=saltylvn/the-factory; REMOTE_REF=refs/heads/main; REMOTE_HOST=github.com
tpath=/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin
no() { echo "trust-check: refused: $1" >&2; exit 10; }
[[ $# -ge 1 ]] || no "no files named"
root="$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/.." 2>/dev/null && pwd -P)" || no "own folder"
[[ "$root/" != */_worktrees/* ]] || no "this checkout is under _worktrees/"
command -v gh >/dev/null 2>&1 || no "gh not found"
g() { env -i PATH="$tpath" HOME="${HOME:-/nonexistent}" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git --no-replace-objects "$@"; }
for f in "$@"; do
  [[ "$f" == /* && -f "$f" && ! -L "$f" ]] || no "not a regular file: ${f##*/}"
  d="$(cd -P -- "$(dirname -- "$f")" 2>/dev/null && pwd -P)" || no "folder of ${f##*/}"
  p="$d/${f##*/}"
  [[ "$p" == "$root/"* && "$p" != */_worktrees/* ]] || no "${f##*/} is not in the main checkout"
  rel="${p#"$root/"}"
  local_sha="$(cd / && g hash-object --no-filters -- "$p" 2>/dev/null)" && [[ "$local_sha" =~ ^[0-9a-f]{40}$ ]] || no "cannot hash $rel"
  j="$(gh api --hostname "$REMOTE_HOST" "repos/$REMOTE_REPO/contents/$rel?ref=$REMOTE_REF" 2>/dev/null)" || no "$rel not readable on $REMOTE_REPO main"
  remote_sha="$(env -i PATH="$tpath" jq -er --arg p "$rel" 'select(type == "object" and .type == "file" and .path == $p) | .sha | select(type == "string" and test("^[0-9a-f]{40}$"))' <<<"$j" 2>/dev/null)" \
    || no "$rel: unexpected answer from GitHub"
  [[ "$local_sha" == "$remote_sha" ]] || no "$rel differs from $REMOTE_REPO main"
done
