#!/usr/bin/env bash
# Tests for the playbook file templates (OPS-230): decision record, phase retro and STATUS shapes.
# Usage: bash tests/templates.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
methods="$here/playbook/methods"
decisions="$here/playbook/decisions"
dec_tpl="$methods/decision-record-template.md"
retro_tpl="$methods/phase-retro-template.md"
status_tpl="$methods/status-template.md"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
has_heading() { grep -Eq "^## $2( |\$)" "$1"; }

test_templates_exist() {
  t [ -f "$dec_tpl" ]
  t [ -f "$retro_tpl" ]
  t [ -f "$status_tpl" ]
}
test_decision_record_headings() {
  for h in Date Status Context "Options considered" Decision Why Consequences; do
    t has_heading "$dec_tpl" "$h"
  done
  t grep -Eq 'accepted.*superseded by' "$dec_tpl"
}
test_retro_headings() {
  for h in Outcome "What worked" "What failed or wasted tokens" "Evaluation check" Lessons "Looking ahead"; do
    t has_heading "$retro_tpl" "$h"
  done
}
test_retro_promotion_rule() {
  t grep -q 'recurred or was expensive' "$retro_tpl"
  t grep -qi 'pruning' "$retro_tpl"
  t grep -q 'playbook/lessons.md' "$retro_tpl"
  t grep -q 'AGENTS.md' "$retro_tpl"
}
test_status_headings() {
  for h in Current "Done since last update" "In progress" Blocked "Next step" "Notes for the next agent"; do
    t has_heading "$status_tpl" "$h"
  done
}
test_status_under_one_screen() {
  t [ "$(wc -l < "$status_tpl")" -le 40 ]
}
test_status_links_generator() {
  t grep -q 'skills/status-report/scripts/status-md.sh' "$status_tpl"
}
test_decisions_readme_links_template_and_supersede_rule() {
  readme="$decisions/README.md"
  t [ -f "$readme" ]
  t grep -q 'decision-record-template.md' "$readme"
  t grep -qi 'supersede' "$readme"
}

test_templates_exist; test_decision_record_headings; test_retro_headings
test_retro_promotion_rule; test_status_headings; test_status_under_one_screen
test_status_links_generator; test_decisions_readme_links_template_and_supersede_rule
echo "templates: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
