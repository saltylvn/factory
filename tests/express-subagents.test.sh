#!/usr/bin/env bash
# OPS-194: Express builds run only as hooked subagents (the `breacher` agent), never inline in the main session.
# Fails if a SKILL.md lacks the rule or says otherwise. Usage: bash tests/express-subagents.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
rule() { grep -q '^\*\*Express (OPS-194):\*\*.*hooked subagent' "$1"; }
# Any line pairing Express with inline permission ("may/can/allowed ... inline", "inline ... is fine/ok").
no() { ! "$@"; }
permissive() { grep -i 'express' "$1" | grep -i 'inline' | grep -i -E '\b(may|can|allowed|permitted|fine|ok)\b' | grep -v -i -E 'never|not|only|refus|must' >/dev/null; }

test_breach_states_rule() { t rule "$here/skills/breach/SKILL.md"; }
test_dispatch_states_rule() { t rule "$here/skills/dispatch/SKILL.md"; }
test_breach_not_permissive() { t no permissive "$here/skills/breach/SKILL.md"; }
test_dispatch_not_permissive() { t no permissive "$here/skills/dispatch/SKILL.md"; }
test_breacher_agent_is_hooked() { t grep -q 'agent-guard.sh breacher' "$here/agents/breacher.md"; }
# Dispatch hands builds to the breacher agent, never to the /breach skill.
test_dispatch_builds_via_agent() { t grep -q 'Agent `breacher`: "Run /breach' "$here/skills/dispatch/SKILL.md"; }
# The checker itself catches a permissive SKILL.
test_detects_bad_skill() {
  local f; f="$(mktemp)"; printf 'In Express, /breach may run inline in the main session.\n' >"$f"
  t permissive "$f"; t no rule "$f"; rm -f "$f"
}
for f in $(declare -F | awk '$3 ~ /^test_/ {print $3}'); do "$f"; done
echo "express-subagents: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
