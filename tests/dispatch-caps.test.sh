#!/usr/bin/env bash
# Tests for skills/dispatch/scripts/caps.sh (normal vs sprint caps).
# Usage: bash tests/dispatch-caps.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
cs="$here/skills/dispatch/scripts/caps.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
NOW=2026-12-08T09:00:00-0700
c() { FACTORY_ROOT="$tmp" DISPATCH_NOW="${2:-$NOW}" bash "$cs" 2>/dev/null; }
sprint() { mkdir -p "$tmp/ops"; printf '%s\n' "$@" > "$tmp/ops/sprint.env"; }
ok='SPRINT_UNTIL=2026-12-14'

test_no_file_is_normal()  { rm -rf "$tmp/ops"; t [ "$(c)" = "6 20 2 5 normal" ]; }
test_active_sprint()      { sprint "$ok" DAILY_BREACHER=20 DAILY_ACTIONS=60 RUN_BREACHER=4 RUN_ACTIONS=8; t [ "$(c)" = "20 60 4 8 sprint" ]; }
test_last_day_still_on()  { sprint "$ok" DAILY_BREACHER=20 DAILY_ACTIONS=60 RUN_BREACHER=4 RUN_ACTIONS=8; t [ "$(c x 2026-12-14T23:00:00-0700)" = "20 60 4 8 sprint" ]; }
test_expired_is_normal()  { sprint "$ok" DAILY_BREACHER=20 DAILY_ACTIONS=60 RUN_BREACHER=4 RUN_ACTIONS=8; t [ "$(c x 2026-12-15T00:00:00-0700)" = "6 20 2 5 normal" ]; }
test_ceiling_clamps()     { sprint "$ok" DAILY_BREACHER=999 DAILY_ACTIONS=999 RUN_BREACHER=99 RUN_ACTIONS=99; t [ "$(c)" = "25 60 4 8 sprint" ]; }
test_bad_value_is_normal(){ sprint "$ok" DAILY_BREACHER=lots DAILY_ACTIONS=60 RUN_BREACHER=4 RUN_ACTIONS=8; t [ "$(c)" = "6 20 2 5 normal" ]; }
test_missing_key_normal() { sprint "$ok" DAILY_BREACHER=20 RUN_BREACHER=4 RUN_ACTIONS=8; t [ "$(c)" = "6 20 2 5 normal" ]; }
test_no_until_is_normal() { sprint DAILY_BREACHER=20 DAILY_ACTIONS=60 RUN_BREACHER=4 RUN_ACTIONS=8; t [ "$(c)" = "6 20 2 5 normal" ]; }
test_never_sourced()      { sprint "$ok" 'DAILY_BREACHER=$(touch '"$tmp"'/pwned)' DAILY_ACTIONS=60 RUN_BREACHER=4 RUN_ACTIONS=8; c >/dev/null; t [ ! -e "$tmp/pwned" ]; }

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "dispatch-caps: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
