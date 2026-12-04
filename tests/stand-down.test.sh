#!/usr/bin/env bash
# Tests for skills/stand-down/scripts/stand-down.sh. Usage: bash tests/stand-down.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
sd="$here/skills/stand-down/scripts/stand-down.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export FACTORY_ROOT="$tmp"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }

test_check_clear_when_no_flag() { bash "$sd" check >/dev/null; t [ $? -eq 0 ]; }
test_on_creates_flag_with_reason() {
  bash "$sd" on "deploy freeze" >/dev/null
  t [ -f "$tmp/.stand-down" ]
  t grep -q '^reason=deploy freeze$' "$tmp/.stand-down"
  t grep -qE '^since=[0-9]{4}-[0-9]{2}-[0-9]{2}T' "$tmp/.stand-down"
}
test_check_blocks_with_exit_3_and_reason() {
  set +e; out="$(bash "$sd" check 2>&1)"; code=$?; set -e
  t [ "$code" -eq 3 ]
  t grep -q 'deploy freeze' <<<"$out"
}
test_on_requires_reason() { set +e; bash "$sd" on >/dev/null 2>&1; code=$?; set -e; t [ "$code" -eq 2 ]; }
test_status_reports_active() { t grep -q 'ACTIVE' <<<"$(bash "$sd" status)"; }
test_off_removes_flag() { bash "$sd" off >/dev/null; t [ ! -e "$tmp/.stand-down" ]; bash "$sd" check >/dev/null; t [ $? -eq 0 ]; }
test_off_when_clear_is_noop() { bash "$sd" off >/dev/null; t [ $? -eq 0 ]; }
test_unknown_command_fails() { set +e; bash "$sd" nope >/dev/null 2>&1; code=$?; set -e; t [ "$code" -eq 2 ]; }
test_reason_newlines_flattened() {
  bash "$sd" on $'line1\nline2' >/dev/null
  t [ "$(grep -c '^reason=' "$tmp/.stand-down")" -eq 1 ]
  t [ "$(wc -l < "$tmp/.stand-down" | tr -d ' ')" -eq 3 ]
  bash "$sd" off >/dev/null
}

test_check_clear_when_no_flag; test_on_creates_flag_with_reason; test_check_blocks_with_exit_3_and_reason
test_on_requires_reason; test_status_reports_active; test_off_removes_flag; test_off_when_clear_is_noop
test_unknown_command_fails; test_reason_newlines_flattened
echo "stand-down: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
