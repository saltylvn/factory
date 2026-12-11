#!/usr/bin/env bash
# Picks the script tests a change affects (GH-178, Speed 4). Read by `scripts/check.sh --changed <base>`.
# Usage: affected-tests.sh <base>        which tests/*.test.sh does the change from <base> affect?
#        affected-tests.sh --check-map   is ops/test-map.tsv complete and well formed? Prints each problem; exit 0 clean, 1 problems.
# Output (stdout, exit 0): "mode=some count=<N> total=<M>" followed by N test paths, one per line, in file order;
#   or one line "mode=full reason=<why>": run every test. Anything else (no mode line, a crash, a short list) also means
#   run everything: check.sh falls back to the full suite. Exit 2: bad usage.
#
# The change is every path in `git diff <base>...HEAD` (the PR), plus uncommitted edits and untracked files, so a local run
# sees unfinished work too. Renames count as both paths. A test is selected when any changed path matches one of its rows
# in ops/test-map.tsv (format and glob rules: the header of that file).
#
# Fail closed (everything runs) when: the diff cannot be read, or there is nothing to compare; the map is missing, malformed or
# incomplete (a tests/*.test.sh with no row, a row naming a missing test); a changed path is unsafe (control characters, "..",
# absolute); a changed path matches no row; or the change touches the machinery that decides what runs: scripts/check.sh,
# scripts/run-script-tests.sh, this script, scripts/ci-check.sh, ops/test-map.tsv or anything under .github/.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
map="ops/test-map.tsv"
mt=(); mg=()            # parallel arrays: the test file (or "-") and the glob of each valid row
problems=""

full() { printf 'mode=full reason=%s\n' "${1//[[:cntrl:]]/ }"; exit 0; }
problem() { problems="${problems}${1}"$'\n'; }

# glob_match <path> <glob>: a glob ending in "/" is a folder prefix; "*" also crosses "/".
glob_match() {
  local p="$1" g="$2"
  [[ "$g" == */ ]] && g="${g}*"
  # shellcheck disable=SC2053  # unquoted on purpose: $g is a glob
  [[ "$p" == $g ]]
}
# catch_all <glob>: a glob made only of "*" reads the whole repo: its test runs on every change but maps no path.
catch_all() { [[ "$1" =~ ^\*+$ ]]; }
# always_full <path>: a change here decides what runs, so everything runs.
always_full() {
  case "$1" in
    scripts/check.sh|scripts/run-script-tests.sh|scripts/affected-tests.sh|scripts/ci-check.sh|ops/test-map.tsv) return 0 ;;
    .github/*|*/.github/*) return 0 ;;
  esac
  return 1
}

# check_map: fills mt/mg with the valid rows and $problems with everything wrong with the map or its match to tests/*.test.sh.
check_map() {
  local line lineno=0 tf gl f i has own p
  if [[ ! -r "$map" ]]; then problem "$map is missing or unreadable"; return; fi
  while IFS= read -r line || [[ -n "$line" ]]; do
    lineno=$((lineno + 1))
    [[ -z "$line" || "$line" == \#* ]] && continue
    tf="${line%%$'\t'*}"; gl="${line#*$'\t'}"
    if [[ "$line" != *$'\t'* || "$gl" == *$'\t'* || -z "$tf" || -z "$gl" ]]; then
      problem "$map:$lineno: want <test file><TAB><path or glob>, got: $line"; continue; fi
    if [[ "$tf" != - && ! "$tf" =~ ^tests/[A-Za-z0-9._-]+\.test\.sh$ ]]; then
      problem "$map:$lineno: the first column must be a tests/*.test.sh file, or - for a path no test covers; got: $tf"; continue; fi
    if [[ "$gl" == /* || "$gl" == *..* || "$gl" == *[[:cntrl:]]* ]]; then
      problem "$map:$lineno: unsafe path or glob (absolute, \"..\" or control characters): $gl"; continue; fi
    if [[ "$tf" != - && ! -f "$tf" ]]; then
      problem "$map:$lineno: $tf does not exist (remove the row, or restore the test)"; continue; fi
    mt[${#mt[@]}]="$tf"; mg[${#mg[@]}]="$gl"
  done < "$map"
  # An inert row ("-": no test covers these paths, the lint steps do) may never cover a test or the files that decide what runs.
  for ((i = 0; i < ${#mt[@]}; i++)); do
    [[ "${mt[$i]}" == - ]] || continue
    for p in tests/*.test.sh scripts/check.sh scripts/run-script-tests.sh scripts/affected-tests.sh scripts/ci-check.sh ops/test-map.tsv .github/workflows/ci.yml; do
      if glob_match "$p" "${mg[$i]}"; then problem "$map: the inert row \"-\" for ${mg[$i]} covers $p, which needs tests"; fi
    done
  done
  for f in tests/*.test.sh; do
    [[ -f "$f" ]] || continue
    has=0; own=0
    for ((i = 0; i < ${#mt[@]}; i++)); do
      [[ "${mt[$i]}" == "$f" ]] || continue
      has=1; glob_match "$f" "${mg[$i]}" && own=1
    done
    if (( has == 0 )); then
      problem "$map: no row for $f"
      problem "  add a line: <test file><TAB><path or glob it covers>, for example: $f<TAB>$f"
      problem "  (one row per path; add rows for the scripts, skills, agents, ops and playbook paths it reads; a test covers its own file)"
    elif (( own == 0 )); then
      problem "$map: $f has rows but none covers its own file (add: $f<TAB>$f)"
    fi
  done
}

if [[ "${1:-}" == --check-map ]]; then
  check_map
  [[ -z "$problems" ]] && exit 0
  printf '%s' "$problems"; exit 1
fi

base="${1:-}"
if [[ -z "$base" || "$base" == -* || "$base" == *..* || ! "$base" =~ ^[A-Za-z0-9._/@^~{}+-]+$ ]]; then
  echo "usage: affected-tests.sh <base-ref> | --check-map" >&2; exit 2; fi

check_map
if [[ -n "$problems" ]]; then full "$(head -n 1 <<<"$problems")"; fi

# The change: committed since the merge base, plus uncommitted tracked edits, plus untracked files (NUL-separated, no renames).
git rev-parse --verify -q "$base^{commit}" >/dev/null 2>&1 || full "cannot read the diff: $base is not a commit here"
list="$(mktemp "${TMPDIR:-/tmp}/affected-tests.XXXXXX")" || full "cannot read the diff: no temp file"
trap 'rm -f "$list"' EXIT
{ git diff --name-only --no-renames -z "$base...HEAD" -- \
  && git diff --name-only --no-renames -z HEAD -- \
  && git ls-files --others --exclude-standard -z; } > "$list" 2>/dev/null || full "cannot read the diff against $base"

sel=$'\n'               # selected tests, newline-delimited
pick() { case "$sel" in *$'\n'"$1"$'\n'*) ;; *) sel="$sel$1"$'\n' ;; esac; }
n=0
while IFS= read -r -d '' p; do
  n=$((n + 1))
  if [[ -z "$p" || "$p" == /* || "$p" == *[[:cntrl:]]* || "$p" == ..* || "$p" == */../* || "$p" == */.. ]]; then full "unsafe path in the diff: $p"; fi
  if always_full "$p"; then full "$p changed: it decides what runs"; fi
  mapped=0
  for ((i = 0; i < ${#mt[@]}; i++)); do
    glob_match "$p" "${mg[$i]}" || continue
    catch_all "${mg[$i]}" && continue
    mapped=1
    [[ "${mt[$i]}" == - ]] || pick "${mt[$i]}"
  done
  (( mapped )) || full "no row in $map covers $p"
done < "$list"
(( n > 0 )) || full "no changes to compare against $base"
for ((i = 0; i < ${#mt[@]}; i++)); do
  if catch_all "${mg[$i]}" && [[ "${mt[$i]}" != - ]]; then pick "${mt[$i]}"; fi
done

count=0; total=0; outl=""
for f in tests/*.test.sh; do
  [[ -f "$f" ]] || continue
  total=$((total + 1))
  case "$sel" in *$'\n'"$f"$'\n'*) count=$((count + 1)); outl="$outl$f"$'\n' ;; esac
done
printf 'mode=some count=%d total=%d\n' "$count" "$total"
printf '%s' "$outl"
