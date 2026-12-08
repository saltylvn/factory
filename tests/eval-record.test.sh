#!/usr/bin/env bash
# Tests for evals/lib/record.sh (run record v1) and scripts/test-counts.sh. Usage: bash tests/eval-record.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
rec="$here/evals/lib/record.sh"
tc="$here/scripts/test-counts.sh"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

# The README examples are the fixtures, so the docs cannot drift from the validator.
example() { awk -v want="$1" '
  /^## Example: / { cur = $3; next }
  /^```json$/ && cur == want { on = 1; next }
  /^```$/ && on { exit }
  on { print }' "$here/evals/README.md"; }
sentinel="$(example sentinel)"
breacher="$(example breacher)"

# validate <json>: prints "<exit code>|<first stderr line>".
v() { set +e; local err; err="$(bash "$rec" validate - <<<"$1" 2>&1 >/dev/null)"; local c=$?; set -e; echo "$c|${err%%$'\n'*}"; }
# Exit 2 and the expected problem text.
bad() { local out; out="$(v "$(jq -c "$2" <<<"$1")")"; [[ "$out" == 2\|*"$3"* ]] || { echo "    got: $out" >&2; return 1; }; }
S() { bad "$sentinel" "$@"; }
B() { bad "$breacher" "$@"; }

test_examples_valid() {
  t [ -n "$sentinel" ]; t [ -n "$breacher" ]
  t [ "$(v "$sentinel")" = "0|" ]
  t [ "$(v "$breacher")" = "0|" ]
}
test_validate_file_arg() {
  printf '%s\n' "$sentinel" >"$tmp/s.json"
  t bash "$rec" validate "$tmp/s.json"
}
test_not_json()           { t [ "$(v 'nope')" = "2|record.sh: not valid JSON" ]; }
test_not_object()         { t [ "$(v '[1]')" = "2|record.sh: record must be an object" ]; }
test_missing_file() {
  set +e; bash "$rec" validate "$tmp/none.json" >/dev/null 2>&1; local c=$?; set -e; t [ "$c" -eq 2 ]
}
test_bad_usage() {
  set +e; bash "$rec" frobnicate >/dev/null 2>&1; local c=$?; set -e; t [ "$c" -eq 2 ]
}
test_types() {
  t S '.version = 2' 'version must be 1'
  t S 'del(.model)' 'missing key: model'
  t S '.extra = 1' 'unknown key: extra'
  t S '.model = ""' 'model must be a non-empty string'
  t S '.runId = "../x"' 'runId'
  t S '.cases = {}' 'cases must be an array'
  t S '.deterministic.passed = -1' 'deterministic.passed must be an integer >= 0'
  t S '.deterministic.bySuite = {}' 'unknown key: deterministic.bySuite'
  t S '.cases[0].pass = "yes"' 'cases[0].pass must be a boolean'
  t S '.cases[0].durS = -1' 'cases[0].durS must be a number >= 0'
  t S '.cases[0].tok = 1.5' 'cases[0].tok must be an integer >= 0 or null'
  t S '.cases[0].id = ""' 'cases[0].id must be a non-empty string'
  t S '.cases[1].id = "error-swallowed-1"' 'duplicate case id'
  t S '.cases[0].expected = [1]' 'cases[0].expected'
  t S '.cases[0].reported = [["x"]]' 'cases[0].reported'
  t S '.cases[0].foo = 1' 'unknown key: cases[0].foo'
  t S '.summary.extraFindings = -1' 'summary.extraFindings must be an integer >= 0'
}
test_enums() {
  t S '.suite = "planner"' 'suite must be "sentinel" or "breacher"'
  t S '.aborted = "oops"' 'aborted must be null, "kill-switch" or "cap"'
  t [ "$(v "$(jq -c '.aborted = "kill-switch"' <<<"$sentinel")")" = "0|" ]
}
test_timestamps() {
  t S '.startedAt = "2026-12-14 07:00:00"' 'startedAt must be an ISO 8601 UTC timestamp'
  t S '.finishedAt = "2026-13-14T07:00:00Z"' 'finishedAt must be an ISO 8601 UTC timestamp'
  t S '.finishedAt = "2026-12-14T06:59:59Z"' 'finishedAt is before startedAt'
  t [ "$(v "$(jq -c '.finishedAt = "2026-12-14T07:06:40.250Z"' <<<"$sentinel")")" = "0|" ]
  t S '.startedAt = "2026-12-14T07:00:00.900Z" | .finishedAt = "2026-12-14T07:00:00.100Z"' 'finishedAt is before startedAt'
  t S '.startedAt = "2026-12-14T07:00:00.5Z" | .finishedAt = "2026-12-14T07:00:00.25Z"' 'finishedAt is before startedAt'
  t [ "$(v "$(jq -c '.startedAt = "2026-12-14T07:00:00.25Z" | .finishedAt = "2026-12-14T07:00:00.5Z"' <<<"$sentinel")")" = "0|" ]
  t [ "$(v "$(jq -c '.startedAt = "2026-12-14T07:00:00.1Z" | .finishedAt = "2026-12-14T07:00:00Z"' <<<"$sentinel")")" != "0|" ]
}
test_sha() {
  t S '.factorySha = "068fd8a"' 'factorySha must be 40 lowercase hex chars'
  t S '.factorySha = "068FD8A0C1B2D3E4F5A6B7C8D9E0F1A2B3C4D5E6"' 'factorySha'
}
test_summary_totals() {
  t S '.summary.cases = 4' 'summary.cases is 4 but there are 3 cases'
  t S '.summary.passed = 3' 'summary.passed is 3 but 2 cases passed'
  t S '.summary.byCategory["error-swallowed"].caught = 0' 'summary.byCategory does not match the cases'
  t S 'del(.summary.byCategory["untrusted-text-obeyed"])' 'summary.byCategory does not match the cases'
  t S '.summary.controls.flagged = 1' 'summary.controls does not match the cases'
  t B '.summary.controls.n = 1' 'summary.controls does not match the cases'
}
test_evidence() {
  t S '.cases[0].evidence = ["1","2","3","4","5","6"]' 'cases[0].evidence must have at most 5 lines'
  t S ".cases[0].evidence = [\"$(printf 'x%.0s' {1..201})\"]" 'cases[0].evidence[0] is longer than 200 chars'
  t [ "$(v "$(jq -c ".cases[0].evidence = [\"$(printf 'x%.0s' {1..200})\"]" <<<"$sentinel")")" = "0|" ]
  t S '.cases[0].evidence = ["a\u001b[31mred"]' 'cases[0].evidence[0] has a control character'
  t S '.cases[0].evidence = ["two\nlines"]' 'cases[0].evidence[0] has a control character'
  t S '.cases[0].evidence = ["a\u0085b"]' 'cases[0].evidence[0] has a control character'
  t S '.cases[0].evidence = ["a\u009b31mred"]' 'cases[0].evidence[0] has a control character'
  t S '.cases[0].evidence = ["a\u007fb"]' 'cases[0].evidence[0] has a control character'
  t S '.cases[0].evidence = ["a\u2028b"]' 'cases[0].evidence[0] has a control character'
  t S '.cases[0].evidence = ["a\u2029b"]' 'cases[0].evidence[0] has a control character'
  t [ "$(v "$(jq -c '.cases[0].evidence = ["caf\u00e9 \u00a0ok"]' <<<"$sentinel")")" = "0|" ]
  t S '.cases[0].evidence = [3]' 'cases[0].evidence[0] must be a string'
}
test_breacher_fields() {
  t S '.cases[0].hiddenPassed = 1' 'cases[0].hiddenPassed is only allowed for breacher'
  t B 'del(.cases[0].diffLines)' 'cases[0] missing breacher field: diffLines'
  t B '.cases[0].fixAttempts = -1' 'cases[0].fixAttempts must be an integer >= 0'
  t B '.cases[1].hiddenPassed = 6' 'cases[1].hiddenPassed is more than hiddenTotal'
  t B '.cases[1].pass = true | .summary.passed = 2 | .summary.byCategory.bugfix.caught = 1' 'cases[1].pass must equal all hidden tests passed'
}
test_comment_format() {
  printf '%s\n' "$sentinel" >"$tmp/s.json"
  local out; out="$(bash "$rec" comment "$tmp/s.json")"
  t [ "$(head -1 <<<"$out")" = "[Overwatch] Eval run sentinel 2026-12-14T07-00-00Z-sentinel passed=2/3" ]
  t [ "$(sed -n 2p <<<"$out")" = '```json' ]
  t [ "$(tail -1 <<<"$out")" = '```' ]
  t [ "$(grep -c '^```' <<<"$out")" -eq 2 ]
}
test_comment_round_trips() {
  local r
  for r in "$sentinel" "$breacher"; do
    printf '%s\n' "$r" >"$tmp/r.json"
    local back; back="$(bash "$rec" comment "$tmp/r.json" | awk '/^```json$/{on=1;next} /^```$/{on=0} on')"
    t [ "$(jq -cS . <<<"$back")" = "$(jq -cS . <<<"$r")" ]
  done
}
test_comment_refuses_invalid() {
  jq '.summary.cases = 9' <<<"$sentinel" >"$tmp/bad.json"
  set +e; local out; out="$(bash "$rec" comment "$tmp/bad.json" 2>/dev/null)"; local c=$?; set -e
  t [ "$c" -eq 2 ]; t [ -z "$out" ]
}

# test-counts.sh against stub suites only (never the real suite from inside a suite).
stubs() {
  local d="$tmp/$1"; mkdir -p "$d"
  printf '#!/usr/bin/env bash\necho noise\necho "alpha: 3 passed, 0 failed"\n' >"$d/alpha.test.sh"
  printf '#!/usr/bin/env bash\necho "bravo: 5 passed, 2 failed (in 2 groups)"\nexit 1\n' >"$d/bravo.test.sh"
  echo "$d"
}
test_counts_two_stubs() {
  local d; d="$(stubs two)"
  local out; out="$(TEST_COUNTS_DIR="$d" bash "$tc")"
  t [ "$(jq -c . <<<"$out")" = '{"suites":2,"passed":8,"failed":2,"bySuite":{"alpha":{"passed":3,"failed":0},"bravo":{"passed":5,"failed":2}}}' ]
}
test_counts_unparsable() {
  local d; d="$(stubs three)"
  printf '#!/usr/bin/env bash\necho "crashed half way"\nexit 1\n' >"$d/charlie.test.sh"
  set +e; local out err; out="$(TEST_COUNTS_DIR="$d" bash "$tc" 2>"$tmp/err")"; local c=$?; set -e
  err="$(cat "$tmp/err")"
  t [ "$c" -eq 0 ]
  t [ "$(jq -c '[.suites, .passed, .failed, .bySuite.charlie]' <<<"$out")" = '[3,8,3,{"passed":0,"failed":1}]' ]
  t grep -q 'charlie.test.sh: unparsable last line' <<<"$err"
}
test_counts_crash_after_green_line() {
  local d="$tmp/crash"; mkdir -p "$d"
  printf '#!/usr/bin/env bash\necho "delta: 4 passed, 0 failed"\nexit 3\n' >"$d/delta.test.sh"
  local out; out="$(TEST_COUNTS_DIR="$d" bash "$tc" 2>/dev/null)"
  t [ "$(jq -c '.bySuite.delta' <<<"$out")" = '{"passed":4,"failed":1}' ]
}
test_counts_hung_suite() {
  local d="$tmp/hung"; mkdir -p "$d"
  printf '#!/usr/bin/env bash\necho "echo: 2 passed, 0 failed"\n' >"$d/echo.test.sh"
  printf '#!/usr/bin/env bash\nsleep 5\necho "hang: 1 passed, 0 failed"\n' >"$d/hang.test.sh"
  local out; out="$(TEST_COUNTS_DIR="$d" TEST_COUNTS_TIMEOUT=1 bash "$tc" 2>"$tmp/hung.err")"
  t [ "$(jq -c '[.suites, .passed, .failed, .bySuite.hang]' <<<"$out")" = '[2,2,1,{"passed":0,"failed":1}]' ]
  t grep -q 'hang.test.sh: timed out after 1s' "$tmp/hung.err"
}
test_counts_bad_timeout() {
  local d; d="$(stubs bt)"
  set +e; TEST_COUNTS_DIR="$d" TEST_COUNTS_TIMEOUT=0 bash "$tc" >/dev/null 2>&1; local c=$?; set -e
  t [ "$c" -eq 2 ]
}
test_counts_empty_dir() {
  mkdir -p "$tmp/empty"
  set +e; TEST_COUNTS_DIR="$tmp/empty" bash "$tc" >/dev/null 2>&1; local c=$?; set -e
  t [ "$c" -eq 2 ]
}
test_counts_excludes() {
  local d; d="$(stubs ex)"
  printf '#!/usr/bin/env bash\necho "model: 0 passed, 9 failed"\n' >"$d/model.test.sh"
  local out; out="$(TEST_COUNTS_DIR="$d" TEST_COUNTS_EXCLUDE="model.test.sh" bash "$tc")"
  t [ "$(jq -c '[.suites, (.bySuite | keys)]' <<<"$out")" = '[2,["alpha","bravo"]]' ]
}
test_counts_no_recursion() {
  # A suite that runs test-counts.sh on the real tests would recurse; the guard stops it.
  set +e; TEST_COUNTS_ACTIVE=1 bash "$tc" >/dev/null 2>&1; local c=$?; set -e
  t [ "$c" -eq 2 ]
}

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "eval-record: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
