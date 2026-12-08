#!/usr/bin/env bash
# Tests scripts/bootstrap.sh skill links in a throwaway HOME. Usage: bash tests/bootstrap.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
run() { HOME="$tmp" GH_CONFIG_DIR="$tmp/gh" bash "$here/scripts/bootstrap.sh"; }

run >/dev/null 2>&1
for s in kill-switch stand-down; do
  t [ -L "$tmp/.claude/skills/$s" ]
  t [ "$(readlink "$tmp/.claude/skills/$s")" = "$here/skills/$s" ]
done
# The alias resolves through the links (stand-down -> kill-switch).
t [ -f "$tmp/.claude/skills/stand-down/../kill-switch/scripts/kill-switch.sh" ]
# Rerun is idempotent: no new links, no warnings about our own links.
out="$(run 2>&1)"
t grep -q '  ok    kill-switch$' <<<"$out"
t grep -q '  ok    stand-down$' <<<"$out"
t [ "$(grep -c '(linked)' <<<"$out" || true)" -eq 0 ]
echo "bootstrap: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
