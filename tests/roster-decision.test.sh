#!/usr/bin/env bash
# Tests for the roster decision record (OPS-195): lifecycle, role id table, alias table, merge wording, link.
# Usage: bash tests/roster-decision.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
rec="$here/playbook/decisions/2026-12-09-agent-roster-and-role-ids.md"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
has() { grep -qF -- "$1" "$rec"; }

t test -f "$rec"
[ -f "$rec" ] || { echo "roster-decision: $pass passed, $fail failed"; exit 1; }

# Lifecycle, in order.
t has "Plan, Approve, Build, Review, Merge, Complete"

# The decided role ids: the one-line list and the table rows must agree, and match the design doc 3.1 list.
expected="plan research commander build build-team review review-team merge report complete dispatch"
listed="$(grep -m1 '^Role ids: ' "$rec" | sed 's/^Role ids: //; s/`//g' || true)"
t [ "$listed" = "$expected" ]
for id in $expected; do
  t grep -qE "^\| \`$id\` \|" "$rec"
done
rows="$(sed -n '/^## Role ids/,/^## Alias table/p' "$rec" | grep -cE '^\| `[a-z-]+` \|' || true)"
t [ "$rows" -eq 11 ]
# Display and legacy names are columns of the role table.
t grep -qE '^\| Role id \| .*Display.* \| .*Legacy' "$rec"
t grep -q 'Command Post Agent' "$rec"
t grep -q 'Debrief Agent' "$rec"

# Alias table with the Overwatch cutover rule.
t grep -qE '^\| `Overwatch` \| .*before.*cutover.*after|^\| `Overwatch` \| .*cutover' "$rec"
for tok in Planner Breacher Sentinel Debrief Recon; do t grep -qE "^\| \`$tok\` \|" "$rec"; done

# Merge-approval wording, verbatim.
t has "Guarded mode, risky paths and anything the merge gate holds are merged by the Commander; in Express the merge gate merges only the easy ones"

# Sub-agent mapping (Commander comment on OPS-195).
for s in code-reviewer security-checker test-writer codebase-searcher docs-status-updater; do t has "\`$s\`"; done

# OPS-234 (a): Express stays off until the four prerequisites land.
merge="$(sed -n '/^## Merge approval/,/^## Sub-agent mapping/p' "$rec")"
t grep -qE 'Express is not on until .*identities.*guard.*evals.*drill' <<<"$merge"

# OPS-234 (b): legacy tokens keep mapping after the rename; no "until" wording on those rows.
for pair in Planner:plan Breacher:build; do
  tok="${pair%%:*}"; id="${pair##*:}"
  row="$(grep -E "^\| \`$tok\` \|" "$rec" || true)"
  t grep -qF "still maps to \`$id\` after the rename" <<<"$row"
  t bash -c '! grep -qi "until" <<<"$1"' _ "$row"
done

# OPS-234 (c): Overwatch row pairs each time window with its role id; each sub-agent row names its role id.
ow="$(grep -E '^\| `Overwatch` \|' "$rec" || true)"
t grep -qE 'at or after the cutover[^;|]*`review`' <<<"$ow"
t grep -qE 'before the cutover[^;|]*`report`[^;|]*`dispatch`' <<<"$ow"
for pair in code-reviewer:review security-checker:review test-writer:build-team codebase-searcher:research docs-status-updater:report; do
  s="${pair%%:*}"; id="${pair##*:}"
  t grep -qE "^\| \`$s\` \| \`$id\`" "$rec"
done

# The record is linked from agents/README.md or playbook/lessons.md.
t grep -q '2026-12-09-agent-roster-and-role-ids.md' "$here/agents/README.md" "$here/playbook/lessons.md"

echo "roster-decision: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
