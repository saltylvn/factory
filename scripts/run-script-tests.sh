#!/usr/bin/env bash
# Runs every <dir>/*.test.sh concurrently and prints the results in file order (SLTY-270, Speed 7).
# Usage: run-script-tests.sh [tests-dir [test-file...]]   (default dir: tests; default files: every <dir>/*.test.sh)
#        With files, only those run (GH-178, check.sh --changed), in the order given, each once. A name that is not an
#        existing <dir>/*.test.sh fails closed with exit 2 before anything runs.
# Jobs:  CHECK_JOBS (positive integer). Default: the CPU count when CI is set, half the CPU count (minimum 2) locally,
#        so a shared Mac keeps headroom. CI runners are dedicated.
# Output: one line per test (its last line, as the serial loop printed); a failed test also prints "  failed: <file>"
#         and its last 25 lines; then the step's wall time and the 5 slowest tests. Exit 0 all passed, 1 any failed, 2 bad usage.
# Each test writes stdout and stderr to its own temp file, so logs never interleave.
set -uo pipefail
dir="${1:-tests}"
[[ -d "$dir" ]] || { echo "run-script-tests: not a directory: $dir" >&2; exit 2; }

cpus="$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 2)"
[[ "$cpus" =~ ^[1-9][0-9]*$ ]] || cpus=2
if [[ -n "${CI:-}" ]]; then default_jobs=$cpus; else default_jobs=$((cpus / 2)); (( default_jobs < 2 )) && default_jobs=2; fi
jobs="${CHECK_JOBS:-$default_jobs}"
[[ "$jobs" =~ ^[1-9][0-9]*$ ]] || { echo "run-script-tests: CHECK_JOBS must be a positive integer, got '$jobs'" >&2; exit 2; }

if (( $# > 1 )); then
  shift; tests=()
  for f in "$@"; do
    [[ "$f" == "$dir"/*.test.sh && "$f" != *..* && -f "$f" ]] || { echo "run-script-tests: not a test file in $dir: '$f'" >&2; exit 2; }
    dup=0; for have in ${tests[@]+"${tests[@]}"}; do [[ "$have" == "$f" ]] && dup=1; done
    (( dup )) || tests+=("$f")
  done
else
  shopt -s nullglob; tests=("$dir"/*.test.sh); shopt -u nullglob
  (( ${#tests[@]} > 0 )) || { echo "  no tests in $dir"; exit 0; }
fi

out="$(mktemp -d "${TMPDIR:-/tmp}/check-tests.XXXXXX")"
trap 'rm -rf "$out"' EXIT
trap 'exit 130' INT TERM
export out

start=$SECONDS
# xargs keeps at most $jobs running; each worker records its exit code and seconds next to its output.
printf '%s\0' "${tests[@]}" | xargs -0 -n1 -P "$jobs" bash -c '
  t="$1"; n="$(basename "$t")"; s=$SECONDS
  bash "$t" >"$out/$n.out" 2>&1; echo $? >"$out/$n.rc"; echo $((SECONDS - s)) >"$out/$n.sec"
' _

fail=0
for t in "${tests[@]}"; do
  n="$(basename "$t")"
  rc="$(cat "$out/$n.rc" 2>/dev/null || echo 1)"
  if [[ -s "$out/$n.out" ]]; then tail -n 1 "$out/$n.out"; else echo "$n: no output"; fi
  if [[ "$rc" != "0" ]]; then
    echo "  failed: $t (exit $rc)"
    tail -n 25 "$out/$n.out" 2>/dev/null | sed 's/^/    /'
    fail=1
  fi
done

slowest="$(for t in "${tests[@]}"; do n="$(basename "$t")"; echo "$(cat "$out/$n.sec" 2>/dev/null || echo 0) $n"; done | sort -rn | head -5 | awk '{printf "%s%ss %s", (NR>1?", ":""), $1, $2}')"
echo "  step wall time $((SECONDS - start))s with $jobs jobs; slowest: $slowest"
exit "$fail"
