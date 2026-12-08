#!/usr/bin/env bash
# Risk check: decides whether a PR is low-risk from one list (ops/risky-paths.txt), so no agent judges risk.
# Usage: risk-check.sh <owner/repo> <pr-number> [lane]   (lane: empty or "prototype")
# Prints RISK=low|risky and REASON=<first match | "over 400 lines" | ...>.
# Exit: 0 low · 1 risky · 2 error (also printed as RISK=risky: an error never passes).
#
# Rules, in order (first hit is the REASON):
#   1. File list must be complete (len(files) == changedFiles; gh caps it at 100).
#   2. Per file: unsafe path (empty, absolute, "..", control chars) -> risky; RENAMED -> risky
#      (the source path is not visible); any glob in the list matches -> risky.
#   3. Default lane: additions + deletions > 400 -> risky.
#   4. Lane "prototype": no size cap; files matching only "deps" globs pass when every added
#      package line names a package whose Tool cell in toolbox/registry.md has it in backticks
#      and whose Verdict is Adopt or Pilot, with a plain version (package.json: digits with an
#      optional ~ ^ < > = prefix; Python: no "@", URL or file: spec). Supported: package.json, requirements*.txt,
#      pyproject.toml; lockfiles pass only alongside a passing manifest; anything else is risky.
# Glob semantics: see the header of ops/risky-paths.txt.
# Env: FACTORY_ROOT (default ~/Builder). Read-only: calls only `gh pr view` and `gh pr diff`.
set -euo pipefail
root="${FACTORY_ROOT:-$HOME/Builder}"
list="$root/ops/risky-paths.txt"; registry="$root/toolbox/registry.md"
repo="${1:-}"; pr="${2:-}"; lane="${3:-}"

say()   { printf 'RISK=%s\nREASON=%s\n' "$1" "$2"; }
err()   { say risky "error: $1"; echo "risk-check.sh: $1" >&2; exit 2; }
risky() { say risky "$1"; exit 1; }

[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || err "bad repo (want owner/repo)"
[[ "$pr" =~ ^[0-9]+$ ]] || err "bad PR number"
case "$lane" in ""|prototype) ;; *) err "unknown lane: $lane" ;; esac
[ -r "$list" ] || err "risky list not readable: $list"

# Load globs with their categories ("#@ <category>" lines start a category).
globs=(); cats=(); cat_now=""
while IFS= read -r line || [ -n "$line" ]; do
  line="${line#"${line%%[![:space:]]*}"}"; line="${line%"${line##*[![:space:]]}"}"
  [ -n "$line" ] || continue
  if [[ "$line" =~ ^#@[[:space:]]*([a-z-]+) ]]; then cat_now="${BASH_REMATCH[1]}"; continue; fi
  [[ "$line" == \#* ]] && continue
  globs+=("$line"); cats+=("$cat_now")
done < "$list"
[ "${#globs[@]}" -gt 0 ] || err "risky list is empty"

json="$(gh pr view "$pr" --repo "$repo" --json files,additions,deletions,changedFiles)" || err "gh pr view failed"
jq -e 'type=="object"
  and (.additions|type=="number") and (.deletions|type=="number") and (.changedFiles|type=="number")
  and (.files|type=="array") and all(.files[]; type=="object" and (.path|type=="string"))' \
  >/dev/null 2>&1 <<<"$json" || err "malformed gh response"

n_files="$(jq '.files|length' <<<"$json")"; changed="$(jq '.changedFiles' <<<"$json")"
[ "$n_files" -eq "$changed" ] || risky "file list incomplete ($n_files of $changed files)"

# One line per file: "ok<TAB>changeType<TAB>path" or "unsafe<TAB>-<TAB><path as JSON>".
rows="$(jq -r '.files[] | (.path | (. == "" or (explode | any(. < 32 or . == 127)) or startswith("/")
  or (split("/") | any(. == "..")))) as $bad
  | if $bad then "unsafe\t-\t\(.path|@json)" else "ok\t\(.changeType // "")\t\(.path)" end' <<<"$json")"

matches() { # matches <path> <glob>: no "/" in glob -> match the file name at any depth
  local p="$1" g="$2"
  # shellcheck disable=SC2053 # unquoted on purpose: $g is a glob
  if [[ "$g" == */* ]]; then [[ "$p" == $g ]]; else [[ "${p##*/}" == $g ]]; fi
}

dep_files=()
while IFS=$'\t' read -r state ct path; do
  [ -n "${state:-}" ] || continue
  [ "$state" = ok ] || risky "unsafe path $path"
  [ "$ct" != RENAMED ] || risky "$path renamed (source path not visible)"
  is_dep=0
  for i in "${!globs[@]}"; do
    matches "$path" "${globs[$i]}" || continue
    if [ "$lane" = prototype ] && [ "${cats[$i]}" = deps ]; then is_dep=1; continue; fi
    risky "$path matches ${globs[$i]}"
  done
  [ "$is_dep" -eq 0 ] || dep_files+=("$path")
done <<<"$rows"

if [ "$lane" != prototype ]; then
  total=$(( $(jq '.additions' <<<"$json") + $(jq '.deletions' <<<"$json") ))
  [ "$total" -le 400 ] || risky "over 400 lines"
  say low "no risky paths, $total lines"; exit 0
fi
[ "${#dep_files[@]}" -gt 0 ] || { say low "prototype lane, no risky paths"; exit 0; }

# --- prototype lane: dependency files must add only registered packages ---
[ -r "$registry" ] || err "registry not readable: $registry"
diff="$(gh pr diff "$pr" --repo "$repo")" || err "gh pr diff failed"

added() { # added <path>: the "+" lines of <path> in the PR diff, without the "+"
  awk -v f="$1" '
    /^diff --git / { n = index($0, " b/"); cur = (n ? substr($0, n + 3) : ""); next }
    /^\+\+\+ / { next }
    /^\+/ && cur == f { print substr($0, 2) }' <<<"$diff"
}
registered() { # registered <name>: Tool cell has `name` and Verdict starts with Adopt or Pilot
  awk -F'|' -v n="$(tr '[:upper:]' '[:lower:]' <<<"$1")" '
    /^\|/ && index(tolower($2), "`" n "`") && $7 ~ /^[[:space:]]*(Adopt|Pilot)/ { found = 1 }
    END { exit !found }' "$registry"
}
need() { registered "$1" || risky "$1 not in toolbox/registry.md ($2)"; }
# Only plain registry versions pass: no npm aliases, git/http/file/link/workspace specs or paths.
plain() { [[ "$1" =~ ^[~^\<\>=]*[0-9][0-9A-Za-z.+-]*$ ]]; }
# Python: a PEP 508 direct reference ("name @ url") or any URL/VCS/file spec is never a registry package.
direct() { [[ "$1" == *@* || "$1" == *://* || "$1" == *file:* ]]; }

manifests=0; locks=()
for path in "${dep_files[@]}"; do
  base="${path##*/}"
  case "$base" in
    package.json)
      while IFS= read -r l; do
        l="$(sed -E 's/^[[:space:]]+|[[:space:]]+$//g' <<<"$l")"
        case "$l" in ""|"{"|"}"|"},"|"]"|"],") continue ;; esac
        [[ "$l" =~ ^\"(dependencies|devDependencies|peerDependencies|optionalDependencies)\":[[:space:]]*\{$ ]] && continue
        [[ "$l" =~ ^\"([^\"]+)\":[[:space:]]*\"([^\"]*)\",?$ ]] || risky "$path line not a registered package"
        name="${BASH_REMATCH[1]}"; ver="${BASH_REMATCH[2]}"
        need "$name" "$path"
        plain "$ver" || risky "$name: not a plain version ($path)"
      done < <(added "$path")
      manifests=$((manifests+1)) ;;
    requirements*.txt)
      while IFS= read -r l; do
        l="$(sed -E 's/^[[:space:]]+|[[:space:]]+$//g' <<<"$l")"
        [[ -z "$l" || "$l" == \#* ]] && continue
        direct "$l" && risky "$path line has a URL or direct reference"
        [[ "$l" =~ ^([A-Za-z0-9][A-Za-z0-9._-]*) ]] || risky "$path line not a registered package"
        need "$(tr '_' '-' <<<"${BASH_REMATCH[1]}")" "$path"
      done < <(added "$path")
      manifests=$((manifests+1)) ;;
    pyproject.toml)
      while IFS= read -r l; do
        l="$(sed -E 's/^[[:space:]]+|[[:space:]]+$//g' <<<"$l")"
        case "$l" in ""|"]"|"],"|\#*) continue ;; esac
        [[ "$l" =~ ^[A-Za-z0-9_-]+[[:space:]]*=[[:space:]]*\[$ ]] && continue
        direct "$l" && risky "$path line has a URL or direct reference"
        [[ "$l" =~ ^\"([A-Za-z0-9][A-Za-z0-9._-]*) ]] || risky "$path line not a registered package"
        need "$(tr '_' '-' <<<"${BASH_REMATCH[1]}")" "$path"
      done < <(added "$path")
      manifests=$((manifests+1)) ;;
    package-lock.json|npm-shrinkwrap.json|pnpm-lock.yaml|yarn.lock|bun.lock|bun.lockb|uv.lock|poetry.lock|Pipfile.lock)
      locks+=("$path") ;;
    *) risky "$path: unsupported dependency file" ;;
  esac
done
[ "${#locks[@]}" -eq 0 ] || [ "$manifests" -gt 0 ] || risky "${locks[0]}: lockfile without a manifest change"
say low "prototype lane, dependency changes use registered packages only"
