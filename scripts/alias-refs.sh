#!/usr/bin/env bash
# Fails if any tracked skill or agent file calls a deprecated alias (stand-down.sh, /sitrep)
# outside the alias folders skills/stand-down/ and skills/sitrep/, so removing the aliases
# cannot silently drop a kill switch check. Path mentions like skills/sitrep are allowed.
# Usage: alias-refs.sh [root]   Exit: 0 ok · 1 references found · 2 bad input
set -euo pipefail
root="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "not a git repo: $root" >&2; exit 2; }
pattern='stand-down\.sh|(^|[^[:alnum:]_./-])/sitrep([^[:alnum:]_-]|$)'
set +e
hits="$(git -C "$root" grep -nIE "$pattern" -- skills agents ':!skills/stand-down' ':!skills/sitrep')"
rc=$?
set -e
[[ $rc -le 1 ]] || { echo "git grep failed in $root" >&2; exit 2; }
if [[ -n "$hits" ]]; then
  printf '%s\n' "$hits" | sed 's/^/  deprecated alias reference: /'
  exit 1
fi
exit 0
