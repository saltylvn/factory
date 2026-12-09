#!/usr/bin/env bash
# Tests for skills/system-design/SKILL.md (OPS-229): frontmatter, the 7 steps in order, the day-one
# list, security, the handoff to /plan, and the no-code, no-ticket-move rule. Usage: bash tests/system-design-skill.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
skill="$here/skills/system-design/SKILL.md"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
# has <regex> : the skill body or frontmatter matches the extended regex (case-insensitive).
has() { grep -qiE -- "$1" "$skill"; }
# ordered <regex>...: each regex first matches on a later line than the one before it.
ordered() {
  local prev=0 re line
  for re in "$@"; do
    line="$(grep -niE -- "$re" "$skill" | head -1 | cut -d: -f1 || true)"
    [[ -n "$line" ]] || { echo "  missing step marker: $re"; return 1; }
    (( line > prev )) || { echo "  out of order: $re (line $line, previous at $prev)"; return 1; }
    prev="$line"
  done
}

# --- File and frontmatter -----------------------------------------------------------------
t [ -f "$skill" ]
if [ ! -f "$skill" ]; then
  echo "pass=$pass fail=$fail (skill missing; the rest cannot run)"; exit 1
fi
t grep -qx 'name: system-design' "$skill"
t grep -qE '^description: "Use before starting any new project or major feature' "$skill"
t bash -c "! awk 'NR==1{next} /^---\$/{exit} /^(allowed-tools|disallowed-tools):/{found=1} END{exit !found}' '$skill'"
# Lint passes for the whole skills dir (frontmatter, name matches folder, links resolve).
t bash -c "bash '$here/scripts/lint-skills.sh' '$here/skills' >/dev/null 2>&1"
# bootstrap.sh links every skills/*/ folder, so the new skill is linked without an edit.
t grep -q 'for s in "\$root"/skills/\*/' "$here/scripts/bootstrap.sh"

# --- The 7 steps, in order -----------------------------------------------------------------
t ordered \
  '^## Step 1.*pillars' \
  '^## Step 2.*requirements' \
  '^## Step 3.*day-one' \
  '^## Step 4.*security' \
  '^## Step 5.*architecture' \
  '^## Step 6.*foresight' \
  '^## Step 7.*(design doc|STOP)'
t bash -c "[ \$(grep -cE '^## Step [0-9]' '$skill') -eq 7 ]"

# --- Defaults line -------------------------------------------------------------------------
t grep -qE '^Defaults:.*CLAUDE\.md' "$skill"
t grep -qE '^Defaults:.*(personal|~/\.claude/CLAUDE\.md)' "$skill"
t grep -qE '^Defaults:.*deviat' "$skill"

# --- Step 3: day-one list -----------------------------------------------------------------
for term in 'source of truth' 'tenancy' 'data isolation' 'auth' 'roles' 'data model' \
  'integrations' 'credentials' 'environments' 'failure handling' 'human approval' \
  'observability' 'cost ceiling'; do
  t has "$term"
done

# --- Step 4: security by design ----------------------------------------------------------
t has 'audit logging'
t has 'prompt.injection'

# --- Boundaries and handoff --------------------------------------------------------------
t has 'never writes code'
t has 'never move.*ticket|never moves? tickets?'
t has '/plan'
t grep -q 'playbook/system-design.md' "$skill"
t grep -qiE 'playbook/system-design\.md.*example|example.*playbook/system-design\.md' "$skill"
t has 'not .*default stack|not a default'

if (( fail == 0 )); then echo "system-design skill: $pass checks passed"; exit 0; fi
echo "system-design skill: $pass passed, $fail failed"; exit 1
