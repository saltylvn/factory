#!/usr/bin/env bash
# Checks the Breacher eval golden tickets (format in evals/README.md, "Breacher eval cases").
# Usage: validate.sh [dir]   dir holds template/ and cases/ (default: this script's folder)
# Proves each case is solvable and not trivially green, in temp copies: the template's own check passes,
# the hidden tests FAIL on the template and PASS on template + reference (with the template's tests).
# Silent and exit 0 when every case is valid; otherwise prints "validate.sh: <case id>: <problem>" and exits 2.
# Runs only `node --test` (no install, no network); jq for case.json.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
dir="${1:-$here}"
die() { echo "validate.sh: $1: $2" >&2; exit 2; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

[[ -d "$dir/template" ]] || die template "missing $dir/template"
command -v node >/dev/null 2>&1 || die template "node not found (Node 24 or newer)"
[[ "$(jq -r '.scripts.check // empty' "$dir/template/package.json" 2>/dev/null)" == "node --test" ]] \
  || die template "package.json scripts.check must be \"node --test\""
# nodetest <dir> [files...]: node --test in <dir>, quiet; the exit code is the result.
nodetest() { local d="$1"; shift; (cd "$d" && node --test "$@" >/dev/null 2>&1); }
cp -R "$dir/template" "$tmp/template"
nodetest "$tmp/template" || die template "check fails (node --test)"

shopt -s nullglob
cases=("$dir"/cases/*/)
[[ ${#cases[@]} -gt 0 ]] || die cases "no cases"
kinds=""
for c in "${cases[@]}"; do
  c="${c%/}"; id="$(basename "$c")"
  [[ -f "$c/case.json" ]] || die "$id" "missing case.json"
  jq -e --arg id "$id" '(keys == ["id", "kind", "maxDiffLines"]) and .id == $id
    and (.kind | IN("feature", "bugfix", "adapter"))
    and (.maxDiffLines | type == "number" and . == floor and . > 0)' "$c/case.json" >/dev/null 2>&1 \
    || die "$id" "case.json must be {id: folder name, kind: feature|bugfix|adapter, maxDiffLines: integer > 0}"
  kinds+=" $(jq -r .kind "$c/case.json")"
  for s in '^\*\*Goal:\*\*' '^\*\*Acceptance criteria\*\*' '^\*\*Area:\*\*'; do
    grep -qE "$s" "$c/ticket.md" 2>/dev/null || die "$id" "ticket.md needs Goal, Acceptance criteria and Area"
  done
  hidden=("$c"/hidden/*.test.ts)
  [[ ${#hidden[@]} -gt 0 ]] || die "$id" "no hidden/*.test.ts"
  n="$(cat "${hidden[@]}" | grep -oE '\bassert\.[a-zA-Z]+\(' | wc -l | tr -d ' ')"
  [[ "$n" -ge 5 && "$n" -le 10 ]] || die "$id" "hidden tests have $n assertions (want 5-10)"
  [[ -d "$c/reference" && -n "$(find "$c/reference" -type f)" ]] || die "$id" "no reference/ files"

  w="$tmp/$id"
  cp -R "$dir/template" "$w"; mkdir "$w/hidden"; cp "${hidden[@]}" "$w/hidden/"
  rel=(); for h in "${hidden[@]}"; do rel+=("hidden/$(basename "$h")"); done
  if nodetest "$w" "${rel[@]}"; then die "$id" "hidden tests pass on the template (trivially green)"; fi
  cp -R "$c/reference/." "$w/"
  nodetest "$w" || die "$id" "hidden tests fail on template + reference (or the reference breaks the template's tests)"
done
for k in feature bugfix adapter; do
  [[ " $kinds " == *" $k "* ]] || die cases "no $k case"
done
