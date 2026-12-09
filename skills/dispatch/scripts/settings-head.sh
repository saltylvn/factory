#!/usr/bin/env bash
# Read ops/dispatch.env as committed at the main checkout's HEAD and compare it with the copy on disk (OPS-192).
# ONE helper for merge-gate.sh and auto-approve.sh, so the git hardening below cannot drift between them.
# Usage: settings-head.sh <root>      (root = the main checkout, FACTORY_ROOT)
# Output: first line STATE=<state>; for ok, the HEAD copy follows.
#   ok          HEAD has the file and the working copy is byte-identical
#   dirty       the working copy differs from HEAD, is unreadable, or exists while HEAD has no copy
#   absent      HEAD has no copy and neither does the disk (an empty config: the callers hold on their own checks)
#   unreadable  not a git checkout, no commit, or the HEAD entry is not a file
# Hardening: the git read runs under `env -i` (PATH and HOME only, no GIT_* from the caller), without system or
# global config, and with --no-replace-objects (which also turns off legacy info/grafts), so a `git replace` ref,
# core.replaceRefBase, GIT_CONFIG_*, GIT_OBJECT_DIRECTORY or GIT_DIR cannot forge what HEAD appears to hold.
# Out of scope: a real commit in the main checkout moves HEAD (reviewed history, not a forgery).
set -uo pipefail
root="${1:-}"; f=ops/dispatch.env
[ -n "$root" ] && [ -d "$root" ] || { echo STATE=unreadable; exit 0; }
g() { env -i PATH="$PATH" HOME="${HOME:-/nonexistent}" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
  git --no-replace-objects -C "$root" "$@"; }
g rev-parse --verify -q 'HEAD^{commit}' >/dev/null 2>&1 || { echo STATE=unreadable; exit 0; }
type="$(g cat-file -t "HEAD:./$f" 2>/dev/null || true)"
w="$({ cat "$root/$f" 2>/dev/null && echo x; } || true)"      # the trailing "x" keeps final newlines
if [ -z "$type" ]; then
  if [ -z "$w" ]; then echo STATE=absent; else echo STATE=dirty; fi; exit 0
fi
[ "$type" = blob ] || { echo STATE=unreadable; exit 0; }
h="$(g show "HEAD:./$f" 2>/dev/null; echo x)"
if [ "$w" = "$h" ]; then echo STATE=ok; printf '%s' "${h%x}"; else echo STATE=dirty; fi
