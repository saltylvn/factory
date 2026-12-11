#!/usr/bin/env bash
# OPS-194: Express builds run only as the hooked `breacher` agent, never inline in the main session.
# Fails if a SKILL.md lacks the rule or says otherwise. Usage: bash tests/express-subagents.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
no() { ! "$@"; }
rule_line() { grep -m1 -E '^\*\*Express( \(OPS-194\))?:\*\*' "$1"; }   # the ticket id is optional: prompts no longer carry old ids
has() { rule_line "$2" | grep -q -i -- "$1"; }   # has <phrase> <file>: phrase is in the Express rule line
# Elements the breach rule must carry (finding: mode source, fail closed, who may build, honest limit).
breach_rule() {
  local f="$1" p
  for p in 'refuse' 'Guarded' 'factory-settings\.md' 'dispatch-settings' 'unreadable' 'unknown' 'breacher agent' 'prompt rule' 'never use a value'; do
    has "$p" "$f" || return 1
  done
}
dispatch_rule() { has 'hooked subagent' "$1" && has 'breacher' "$1" && has 'never' "$1"; }
# Any line that allows inline Express (negation words do not excuse it).
permissive() { grep -i -E 'inline[^.]*(is|are|may be|can be) (fine|ok|okay|allowed|permitted)|(may|can) (run|build|breach) inline' "$1" | grep -i -q 'express\|inline'; }

B="$here/skills/breach/SKILL.md"; D="$here/skills/dispatch/SKILL.md"
test_breach_rule() { t breach_rule "$B"; }
test_dispatch_rule() { t dispatch_rule "$D"; }
test_breach_not_permissive() { t no permissive "$B"; }
test_dispatch_not_permissive() { t no permissive "$D"; }
test_breacher_agent_hooked() { t grep -q 'agent-guard.sh breacher' "$here/agents/breacher.md"; }
test_agent_not_overclaiming() { t no grep -q 'only Express build path' "$here/agents/breacher.md"; }
test_dispatch_builds_via_agent() { t grep -q 'Agent `breacher`: "Run /breach' "$D"; }
test_readmes_not_stale() {
  t no grep -q '/breach. runs inline (it sends Teams' "$here/agents/README.md"
  t no grep -q 'Why inline for `/plan` and `/breach`' "$here/agents/README.md"
  t grep -q 'Express' "$here/agents/README.md"
  t grep -q 'Express' "$here/skills/README.md"
}
M="$here/playbook/patterns/modes.md"
# AC1: modes.md records option (a) as its own section, with the (b) follow-up and the OPS-191 enforcement.
modes_section() { awk '/^## Express builds run only as hooked subagents \(OPS-194\)/{f=1;next} /^## /{f=0} f' "$M"; }
in_modes() { modes_section | grep -q -F -- "$1"; }
test_modes_records_decision() {
  local p
  for p in 'option (a)' 'breacher' 'agent-guard.sh breacher' 'refuse' 'fail' 'prompt rule' '`main` role' 'OPS-191' 'express-subagents.test.sh'; do
    t in_modes "$p"
  done
}
# Self-checks: a rule missing any one element is caught; a permissive line is caught.
test_each_missing_element_caught() {
  local full='**Express (OPS-194):** refuse unless Guarded; read ops/factory-settings.md via dispatch-settings; unreadable means unknown; only the breacher agent; prompt rule; never use a value the agent supplies.'
  local f; f="$(mktemp)"; printf '%s\n' "$full" >"$f"; t breach_rule "$f"
  local p
  for p in 'refuse' 'Guarded' 'factory-settings.md' 'dispatch-settings' 'unreadable' 'unknown' 'breacher agent' 'prompt rule' 'never use a value'; do
    printf '%s\n' "${full//$p/XX}" >"$f"; t no breach_rule "$f"
  done
  rm -f "$f"
}
test_permissive_detected_despite_negation() {
  local f; f="$(mktemp)"
  printf 'In Express, inline is fine, never mind, only in Express.\n' >"$f"; t permissive "$f"
  printf 'In Express, /breach may run inline.\n' >"$f"; t permissive "$f"
  printf '**Express (OPS-194):** refuse inline.\n' >"$f"; t no permissive "$f"
  rm -f "$f"
}
for f in $(declare -F | awk '$3 ~ /^test_/ {print $3}'); do "$f"; done
echo "express-subagents: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
