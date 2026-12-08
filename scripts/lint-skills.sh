#!/usr/bin/env bash
# Lints Special Ops skills: each declares how it uses Linear (and names its agent with
# 'agent-name:', not the old 'call-sign:'), and every skill that
# writes to Linear follows the comms protocol (playbook/patterns/agent-comms.md);
# Sentinel must tag findings from playbook/patterns/review-categories.md.
# Usage: lint-skills.sh [skills-dir]   Exit: 0 ok · 1 violations · 2 bad input
set -euo pipefail
dir="${1:-$(cd "$(dirname "$0")/.." && pwd)/skills}"
[[ -d "$dir" ]] || { echo "skills dir not found: $dir" >&2; exit 2; }
fail=0
for f in "$dir"/*/SKILL.md; do
  [[ -e "$f" ]] || continue
  grep -q '^  team: special-ops' "$f" || continue
  if grep -q '^  call-sign:' "$f"; then echo "  metadata key 'call-sign:' was renamed to 'agent-name:': $f"; fail=1; fi
  mode="$(sed -n 's/^  linear: *//p' "$f" | head -1)"
  case "$mode" in
    read|none) ;;
    write) grep -q 'agent-comms\.md' "$f" || { echo "  writes to Linear without agent-comms.md: $f"; fail=1; } ;;
    *) echo "  missing or bad 'linear: read|write|none' in metadata: $f"; fail=1 ;;
  esac
done
# Sentinel tags every finding from the fixed list, so findings.sh can count repeats.
s="$dir/sentinel/SKILL.md"
if [[ -e "$s" ]] && ! grep -q 'review-categories\.md' "$s"; then
  echo "  Sentinel does not reference review-categories.md: $s"; fail=1
fi
exit "$fail"
