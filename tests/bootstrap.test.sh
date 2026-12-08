#!/usr/bin/env bash
# Tests scripts/bootstrap.sh against a throwaway HOME: skills get linked, rerun changes nothing.
# Usage: bash tests/bootstrap.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/home" "$tmp/bin"
# Stub gh so the check never reaches the network.
printf '#!/usr/bin/env bash\nexit 1\n' > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
run() { HOME="$tmp/home" PATH="$tmp/bin:$PATH" bash "$here/scripts/bootstrap.sh"; }
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
skills="$tmp/home/.claude/skills"

first="$(run)"
t [ "$(readlink "$skills/status-report")" = "$here/skills/status-report" ]
t [ "$(readlink "$skills/sitrep")" = "$here/skills/sitrep" ]
t grep -qF "status-report (linked)" <<<"$first"
t grep -qF "sitrep (linked)" <<<"$first"
snap() { (cd "$tmp/home" && find . | sort && find . -type l -exec readlink {} \; | sort); }
before="$(snap)"
second="$(run)"
t [ "$(snap)" = "$before" ]                       # idempotent: nothing new on rerun
t [ "$(grep -c '(linked)' <<<"$second" || true)" -eq 0 ]
t grep -qE '^  ok +status-report$' <<<"$second"
t grep -qE '^  ok +sitrep$' <<<"$second"

# kill-switch and its stand-down alias are linked, and the alias resolves through the links.
for s in kill-switch stand-down; do
  t [ "$(readlink "$skills/$s")" = "$here/skills/$s" ]
  t grep -qE "^  ok +$s\$" <<<"$second"
done
t [ -f "$skills/stand-down/../kill-switch/scripts/kill-switch.sh" ]

echo "bootstrap: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
