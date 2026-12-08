#!/usr/bin/env bash
# Deterministic test counts for eval records (design doc 3.4). Runs every tests/*.test.sh once
# and prints {suites, passed, failed, bySuite: {<name>: {passed, failed}}}, parsed from each
# suite's last line "<name>: N passed, M failed". No model calls.
# A suite whose last line does not parse counts as 0 passed, 1 failed (note on stderr); a suite
# that exits non-zero while reporting 0 failed counts 1 failed too, so a crash is never green.
# Env: TEST_COUNTS_DIR (default tests/), TEST_COUNTS_EXCLUDE (space-separated file names to skip,
# for eval suites that call models: none today). Exit 2 on no suites or a recursive run.
set -euo pipefail
die() { echo "test-counts.sh: $*" >&2; exit 2; }
root="$(cd "$(dirname "$0")/.." && pwd)"

# A suite that ran this script on the real tests would run every suite again, forever.
[[ -z "${TEST_COUNTS_ACTIVE:-}" || -n "${TEST_COUNTS_DIR:-}" ]] \
  || die "recursive run: a suite called test-counts.sh without TEST_COUNTS_DIR"
dir="${TEST_COUNTS_DIR:-$root/tests}"
[[ -d "$dir" ]] || die "no tests directory: $dir"
export TEST_COUNTS_ACTIVE=1

exclude=" ${TEST_COUNTS_EXCLUDE:-} "
out="$(mktemp)"; trap 'rm -f "$out"' EXIT
results=""
n=0
for t in "$dir"/*.test.sh; do
  [[ -e "$t" ]] || continue
  file="$(basename "$t")"
  [[ "$exclude" == *" $file "* ]] && continue
  n=$((n+1))
  set +e; bash "$t" >"$out" 2>/dev/null; code=$?; set -e
  last="$(grep -v '^[[:space:]]*$' "$out" | tail -1 || true)"
  if [[ "$last" =~ ^([A-Za-z0-9._-]+):\ ([0-9]+)\ passed,\ ([0-9]+)\ failed($|[^0-9A-Za-z]) ]]; then
    name="${BASH_REMATCH[1]}"; p="${BASH_REMATCH[2]}"; f="${BASH_REMATCH[3]}"
    if [[ $code -ne 0 && $f -eq 0 ]]; then
      echo "test-counts.sh: $file exited $code with 0 failed; counted as 1 failed" >&2; f=1
    fi
  else
    echo "test-counts.sh: $file: unparsable last line; counted as failed" >&2
    name="${file%.test.sh}"; p=0; f=1
  fi
  results+="$(jq -cn --arg n "$name" --argjson p "$p" --argjson f "$f" '{name: $n, passed: $p, failed: $f}')"$'\n'
done
[[ $n -gt 0 ]] || die "no test suites in $dir"

printf '%s' "$results" | jq -cs --argjson n "$n" '{
  suites: $n,
  passed: (map(.passed) | add),
  failed: (map(.failed) | add),
  bySuite: (group_by(.name) | map({key: .[0].name,
    value: {passed: (map(.passed) | add), failed: (map(.failed) | add)}}) | from_entries)
}'
