#!/usr/bin/env bash
# Asserts each agent's model (the Commander's model ladder). Usage: bash tests/agent-models.test.sh
# Each line below is the agent's model; a later change is a visible diff here.
# Ladder: Haiku research and status (OPS-231); Sonnet slice runners (OPS-246); Opus planning and review (OPS-246 reverses OPS-235); Breacher on Opus until OPS-218 decides.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
model_of() { awk '/^---$/{n++; next} n==1 && /^model:/{print $2; exit}' "$here/agents/$1.md"; }
expect() { # expect <agent> <model>
  local got; got="$(model_of "$1")"
  if [ "$got" = "$2" ]; then pass=$((pass+1)); else echo "  FAIL: agents/$1.md model is '${got:-missing}', want '$2'"; fail=$((fail+1)); fi
}
# Research and status: Haiku (OPS-231).
expect recon haiku
expect overwatch haiku
# Reviewer on Opus, its slice runners on Sonnet (OPS-246).
expect sentinel opus
expect sentinel-team sonnet
# Planning and builder: Opus until OPS-218 decides (human decision).
expect breacher opus
expect planner opus
echo "agent-models: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
