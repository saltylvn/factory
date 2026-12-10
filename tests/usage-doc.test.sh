#!/usr/bin/env bash
# Tests for playbook/patterns/usage-efficiency.md (OPS-201): sections, CLAUDE.md budget, links, roster match. Usage: bash tests/usage-doc.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
doc="$here/playbook/patterns/usage-efficiency.md"
ids="$here/ops/identities.tsv"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
# section <heading>: the body of one "## " section of the doc (up to the next "## ").
section() { awk -v h="$1" 'index($0, "## ") == 1 { on = (index($0, h) > 0); next } on' "$doc"; }

# The doc exists and has the four required sections.
t [ -f "$doc" ]
for h in "Model ladder" "Sessions" "CLAUDE.md budget" "Memory"; do
  t grep -q "^## $h" "$doc"
done

# Model ladder: Sonnet default, Opus only for hard planning, Haiku for grunt work, up one model after two misses.
t grep -q 'Sonnet' <(section "Model ladder")
t grep -q 'Opus' <(section "Model ladder")
t grep -q 'Haiku' <(section "Model ladder")
t grep -qi 'hard planning' <(section "Model ladder")
t grep -q 'two misses' <(section "Model ladder")
t grep -q 'Opus for hard planning and the reviewer (Sentinel)' <(section "Model ladder")
t grep -q 'Sentinel slice runners' <(section "Model ladder")

# Sessions: short sessions and /clear between tickets.
t grep -q '/clear' <(section "Sessions")

# CLAUDE.md budget: the doc states the limit, and the real CLAUDE.md stays within it.
t grep -q '60 lines' <(section "CLAUDE.md budget")
t [ "$(wc -l < "$here/CLAUDE.md")" -le 60 ]

# Memory: the three homes and the never-duplicated rule.
t grep -qi 'auto-memory' <(section "Memory")
t grep -q 'lessons.md' <(section "Memory")
t grep -q 'playbook/decisions/' <(section "Memory")
t grep -qi 'never duplicated' <(section "Memory")

# Linked from the playbook index or the CLAUDE.md map.
t bash -c "grep -q 'usage-efficiency.md' '$here/playbook/README.md' || grep -q 'usage-efficiency.md' '$here/CLAUDE.md'"

# Model ladder matches the model column of ops/identities.tsv once that column exists (Roster 2).
if [ -f "$ids" ] && grep -q '^# Columns.*model' "$ids"; then
  col="$(grep '^# Columns' "$ids" | sed 's/^# Columns (tab-separated)://' | tr -s ' \t' '\n\n' | grep -v '^$' | grep -n '^model$' | cut -d: -f1)"
  models="$(awk -F'\t' -v c="$col" '!/^#/ && NF >= c { print $c }' "$ids" | grep -v '^-$' | sort -u || true)"
  for m in $models; do
    t grep -qi "$m" <(section "Model ladder")
  done
else
  echo "  skip: ops/identities.tsv has no model column yet (test runs after Roster 2 merges)"
fi

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
