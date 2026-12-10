#!/usr/bin/env bash
# Tests for skills/sentinel/scripts/ac-lines.sh (per-criterion results from a Sentinel review body)
# and the AC-line pass-through in teams.sh. Usage: bash tests/sentinel-ac-lines.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
as="$here/skills/sentinel/scripts/ac-lines.sh"; ts="$here/skills/sentinel/scripts/teams.sh"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
code_of() { set +e; bash "$as" <<<"$1" >/dev/null 2>&1; local c=$?; set -e; echo "$c"; }
rep() { jq -cn --arg t "$1" --arg r "$2" '{team:$t, report:$r}'; }

body=$'[Sentinel] Round 1/3 · CHANGES\nAC1 PASS tests/a.test.sh test_parse covers it\nAC2 FAIL src/b.sh:12 ignores the cap\nAC3 GAP\nFAIL [cat:criterion-unmet] [Team Bravo] AC2: cap ignored'

test_pass_fail_gap() {
  t [ "$(bash "$as" <<<"$body" | jq -c .)" = '[{"n":1,"result":"PASS","evidence":"tests/a.test.sh test_parse covers it"},{"n":2,"result":"FAIL","evidence":"src/b.sh:12 ignores the cap"},{"n":3,"result":"GAP","evidence":""}]' ]
}
# Output is in criterion order, whatever order the review lists them in.
test_sorted_by_n() {
  t [ "$(bash "$as" <<<$'AC10 PASS x\nAC2 PASS y' | jq -c 'map(.n)')" = '[2,10]' ]
}
test_evidence_truncated() {
  local long; long="AC1 PASS $(printf 'e%.0s' $(seq 1 400))"
  t [ "$(bash "$as" <<<"$long" | jq '.[0].evidence | length')" -eq 200 ]
}
test_control_chars_stripped() {
  t [ "$(bash "$as" <<<$'AC1 PASS a\tb\x01c\r' | jq -r '.[0].evidence')" = "abc" ]
}
# Anchored lines only: quoted, indented or mid-line AC text is data and never counts.
test_quoted_ignored() {
  t [ "$(bash "$as" <<<$'> AC1 PASS quoted\n  AC2 PASS indented\nnote: AC3 PASS mid-line\nFAIL [cat:other] AC4 FAIL inside\nAC5 PASS real' | jq -c 'map(.n)')" = '[5]' ]
}
# Only PASS, FAIL and GAP are results; anything else is not an AC line (the record builder sees a gap).
test_unknown_result_ignored() {
  t [ "$(bash "$as" <<<$'AC1 OK fine\nAC2 pass lower\nAC0 PASS zero\nAC3PASS nospace\nAC4 PASSED x\nAC5 GAP' | jq -c 'map(.n)')" = '[5]' ]
}
test_duplicate_conflict_exit_2() { t [ "$(code_of $'AC1 PASS a\nAC1 FAIL b')" -eq 2 ]; }
# The same criterion with the same result (e.g. Team Bravo's line and Sentinel's) is listed once.
test_duplicate_same_result_once() {
  t [ "$(bash "$as" <<<$'AC1 PASS first\nAC1 PASS second' | jq -c .)" = '[{"n":1,"result":"PASS","evidence":"first"}]' ]
}
test_none_is_empty() { t [ "$(bash "$as" <<<$'[Sentinel] Round 1/3 · APPROVE\nPASS all good' | jq -c .)" = '[]' ]; }
test_empty_input()   { t [ "$(bash "$as" </dev/null | jq -c .)" = '[]' ]; }

# teams.sh passes AC lines through untouched, before the findings; it still prints FAIL lines as today.
test_teams_passes_ac_lines() {
  local out; out="$( { rep bravo $'AC1 PASS tests/x covers it\nAC2 GAP  no test found\nPASS tests cover new logic\nFAIL [cat:criterion-unmet] AC2: no evidence'; rep alpha $'PASS no secrets\n> AC9 PASS quoted'; } | jq -cs . | bash "$ts")"
  t [ "$out" = "AC1 PASS tests/x covers it
AC2 GAP  no test found
FAIL [cat:criterion-unmet] [Team Bravo] AC2: no evidence" ]
}
# AC lines are not PASS/FAIL check lines: a Team that sent only AC lines still exits 3.
test_teams_ac_only_still_exit_3() {
  set +e; { rep alpha 'PASS ok'; rep bravo 'AC1 PASS x'; } | jq -cs . | bash "$ts" >/dev/null 2>&1; local c=$?; set -e
  t [ "$c" -eq 3 ]
}

# The skills name the formats the scripts read.
test_breach_skill_acceptance_section() {
  t grep -qF 'AC<n> → <test name or check command>' "$here/skills/breach/SKILL.md"
  t grep -qF 'AC<n> → none (<why>)' "$here/skills/breach/SKILL.md"
}
test_sentinel_skills_ac_lines() {
  t grep -qF 'AC<n> PASS|FAIL|GAP <evidence>' "$here/skills/sentinel/SKILL.md"
  t grep -qF 'AC<n> PASS|FAIL|GAP <evidence>' "$here/skills/sentinel/team.md"
  t grep -qF 'scripts/ac-lines.sh' "$here/skills/sentinel/SKILL.md"
}

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "sentinel-ac-lines: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
