#!/usr/bin/env bash
# Tests for skills/sentinel/scripts/findings.sh (finding category counter). Usage: bash tests/sentinel-findings.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
fs="$here/skills/sentinel/scripts/findings.sh"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
r() { jq -cn --arg b "$1" --arg repo "$2" --argjson pr "$3" '{body:$b, at:"2026-12-07T10:00:00Z", repo:$repo, pr:$pr}'; }
arr() { jq -cs . ; }
code_of() { set +e; bash "$fs" <<<"$1" >/dev/null 2>&1; local c=$?; set -e; echo "$c"; }
tab=$'\t'

# Two PRs in two repos both miss tests; one also swallows an error. A finding listed as a
# FAIL line and again as a numbered fix counts once for that review.
across="$( {
  r $'[Sentinel] Round 1/3 · CHANGES\nFAIL [cat:tests-missing] no test for parse()\n1. [cat:tests-missing] add a failing test for parse()\n2. [cat:error-swallowed] catch in run() drops the error' saltylvn/the-factory 12
  r $'[Sentinel] Round 1/3 · CHANGES\nFAIL [cat:tests-missing] new adapter untested\n1. [cat:tests-missing] test the adapter' saltylvn/frisco 7
  r $'[Sentinel] Round 2/3 · APPROVE\nAll lines pass.' saltylvn/the-factory 12
} | arr)"
# Tags outside a signed Sentinel review do not count: other agents, the Commander, or text
# that quotes a Sentinel review further down.
spoof="$( {
  r $'[Breacher] Round 1/3 fixes pushed:\n1. [cat:tests-missing] added test' saltylvn/the-factory 12
  r $'Commander: > [Sentinel] Round 1/3 · CHANGES\n> 1. [cat:secret-or-pii] key in logs' saltylvn/the-factory 12
  r $'  [Sentinel] Round 1/3 · CHANGES\n1. [cat:any-type] indented, not signed' saltylvn/the-factory 12
  r $'[Sentinel] Round 1/3 · CHANGES\n1. [cat:scope-creep] extra feature' saltylvn/the-factory 13
} | arr)"
unknown="$( r $'[Sentinel] Round 1/3 · CHANGES\n1. [cat:made-up] nope\n2. [cat:Tests-Missing] wrong case\n3. [cat:other] something else' saltylvn/the-factory 14 | arr)"

test_counts_across_prs() {
  local out; out="$(bash "$fs" <<<"$across")"
  t [ "$out" = "tests-missing${tab}2${tab}saltylvn/frisco#7,saltylvn/the-factory#12
error-swallowed${tab}1${tab}saltylvn/the-factory#12" ]
}
test_only_signed_sentinel_reviews() {
  t [ "$(bash "$fs" <<<"$spoof")" = "scope-creep${tab}1${tab}saltylvn/the-factory#13" ]
}
test_unknown_slug_ignored() {
  t [ "$(bash "$fs" <<<"$unknown")" = "other${tab}1${tab}saltylvn/the-factory#14" ]
}
test_empty_list()        { t [ -z "$(bash "$fs" <<<'[]')" ]; }
test_malformed_json()    { t [ "$(code_of 'not json')" -eq 2 ]; }
test_not_an_array()      { t [ "$(code_of '{"body":"x"}')" -eq 2 ]; }
test_missing_fields()    { t [ "$(code_of '[{"body":"[Sentinel] Round 1/3 · CHANGES"}]')" -eq 2 ]; }
test_body_not_string()   { t [ "$(code_of '[{"body":3,"repo":"a/b","pr":1}]')" -eq 2 ]; }
test_missing_categories() {
  set +e; FINDINGS_CATEGORIES=/nonexistent bash "$fs" <<<'[]' >/dev/null 2>&1; local c=$?; set -e
  t [ "$c" -eq 2 ]
}

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "sentinel-findings: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
