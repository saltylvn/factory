#!/usr/bin/env bash
# Asserts Sentinel runs on Opus and its slice runners (sentinel-team) on Sonnet (Commander order 2026-12-09, OPS-246; reverses OPS-235). Usage: bash tests/agent-models.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
model_of() { awk '/^---$/{n++; next} n==1 && /^model:/{print $2; exit}' "$here/agents/$1.md"; }
t [ "$(model_of sentinel)" = "opus" ]
t [ "$(model_of sentinel-team)" = "sonnet" ]
t [ "$(model_of breacher)" = "sonnet" ]
echo "agent-models: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
