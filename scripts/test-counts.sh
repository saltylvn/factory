#!/usr/bin/env bash
# Deterministic test counts for eval records (design doc 3.4). Runs every tests/*.test.sh once
# and prints {suites, passed, failed, bySuite: {<name>: {passed, failed}}}, parsed from each
# suite's last line "<name>: N passed, M failed". No model calls.
# A suite whose last line does not parse counts as 0 passed, 1 failed (note on stderr); a suite
# that exits non-zero while reporting 0 failed counts 1 failed too, so a crash is never green.
# A suite that runs longer than TEST_COUNTS_TIMEOUT seconds (default 300) is stopped and counts as
# 0 passed, 1 failed, so a hung suite never hangs an unattended eval run.
# Env: TEST_COUNTS_DIR (default tests/), TEST_COUNTS_EXCLUDE (space-separated file names to skip,
# for eval suites that call models: none today), TEST_COUNTS_TIMEOUT.
# Exit 2 on no suites, a bad timeout, no `timeout` command or a recursive run.
set -euo pipefail
die() { echo "test-counts.sh: $*" >&2; exit 2; }
root="$(cd "$(dirname "$0")/.." && pwd)"

# A suite that ran this script on the real tests would run every suite again, forever.
[[ -z "${TEST_COUNTS_ACTIVE:-}" || -n "${TEST_COUNTS_DIR:-}" ]] \
  || die "recursive run: a suite called test-counts.sh without TEST_COUNTS_DIR"
dir="${TEST_COUNTS_DIR:-$root/tests}"
[[ -d "$dir" ]] || die "no tests directory: $dir"
limit="${TEST_COUNTS_TIMEOUT:-300}"
[[ "$limit" =~ ^[1-9][0-9]*$ ]] || die "TEST_COUNTS_TIMEOUT must be a whole number of seconds >= 1"
command -v timeout >/dev/null 2>&1 || die "timeout command not found (coreutils)"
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
  set +e; timeout -k 5 "$limit" bash "$t" >"$out" 2>/dev/null; code=$?; set -e
  if [[ $code -eq 124 || $code -eq 137 ]]; then
    echo "test-counts.sh: $file: timed out after ${limit}s; counted as failed" >&2
    results+="$(jq -cn --arg n "${file%.test.sh}" '{name: $n, passed: 0, failed: 1}')"$'\n'
    continue
  fi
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
