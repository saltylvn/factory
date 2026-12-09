#!/usr/bin/env bash
# Asserts the reviewer agents run on Sonnet (Commander decision 2026-12-09, OPS-235). Usage: bash tests/agent-models.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
model_of() { awk '/^---$/{n++; next} n==1 && /^model:/{print $2; exit}' "$here/agents/$1.md"; }
for a in sentinel sentinel-team; do
  t [ "$(model_of "$a")" = "sonnet" ]
done
echo "agent-models: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
