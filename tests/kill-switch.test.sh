#!/usr/bin/env bash
# Tests for skills/kill-switch/scripts/kill-switch.sh and its stand-down.sh alias.
# Usage: bash tests/kill-switch.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
ks="$here/skills/kill-switch/scripts/kill-switch.sh"
alias_sh="$here/skills/stand-down/scripts/stand-down.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export FACTORY_ROOT="$tmp"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
code_of() { set +e; "$@" >/dev/null 2>&1; local c=$?; set -e; echo "$c"; }

test_check_clear_when_no_flag() { t [ "$(code_of bash "$ks" check)" -eq 0 ]; }
test_on_creates_flag_with_reason() {
  bash "$ks" on "deploy freeze" >/dev/null
  t [ -f "$tmp/.kill-switch" ]
  t [ ! -e "$tmp/.stand-down" ]
  t grep -q '^reason=deploy freeze$' "$tmp/.kill-switch"
  t grep -qE '^since=[0-9]{4}-[0-9]{2}-[0-9]{2}T' "$tmp/.kill-switch"
}
test_check_blocks_with_exit_3_and_reason() {
  set +e; out="$(bash "$ks" check 2>&1)"; code=$?; set -e
  t [ "$code" -eq 3 ]
  t grep -q 'deploy freeze' <<<"$out"
}
test_on_requires_reason() { t [ "$(code_of bash "$ks" on)" -eq 2 ]; }
test_status_reports_active() { t grep -q 'ACTIVE' <<<"$(bash "$ks" status)"; }
test_off_removes_flag() {
  bash "$ks" off >/dev/null; t [ ! -e "$tmp/.kill-switch" ]
  t [ "$(code_of bash "$ks" check)" -eq 0 ]
}
test_off_when_clear_is_noop() { t [ "$(code_of bash "$ks" off)" -eq 0 ]; }
test_unknown_command_fails() { t [ "$(code_of bash "$ks" nope)" -eq 2 ]; }
test_reason_newlines_flattened() {
  bash "$ks" on $'line1\nline2' >/dev/null
  t [ "$(grep -c '^reason=' "$tmp/.kill-switch")" -eq 1 ]
  t [ "$(wc -l < "$tmp/.kill-switch" | tr -d ' ')" -eq 3 ]
  bash "$ks" off >/dev/null
}
# Fail closed: the legacy flag alone still stops everything; off clears both.
test_legacy_flag_blocks_check() {
  printf 'reason=old freeze\nsince=2026-12-01T00:00:00Z\nby=t\n' > "$tmp/.stand-down"
  set +e; out="$(bash "$ks" check 2>&1)"; code=$?; set -e
  t [ "$code" -eq 3 ]
  t grep -q 'old freeze' <<<"$out"
  t grep -q 'ACTIVE' <<<"$(bash "$ks" status)"
}
test_legacy_flag_blocks_even_without_reason() {
  : > "$tmp/.stand-down"; t [ "$(code_of bash "$ks" check)" -eq 3 ]; rm -f "$tmp/.stand-down"
}
test_off_removes_both_flags() {
  printf 'reason=a\n' > "$tmp/.stand-down"; bash "$ks" on "b" >/dev/null
  bash "$ks" off >/dev/null
  t [ ! -e "$tmp/.stand-down" ]; t [ ! -e "$tmp/.kill-switch" ]
  t [ "$(code_of bash "$ks" check)" -eq 0 ]
}
# Alias: stand-down.sh forwards args and exit codes, with one deprecation line on stderr.
test_alias_forwards_args_and_codes() {
  t [ "$(code_of bash "$alias_sh" check)" -eq 0 ]
  bash "$alias_sh" on "via alias" >/dev/null 2>&1
  t grep -q '^reason=via alias$' "$tmp/.kill-switch"
  t [ "$(code_of bash "$alias_sh" check)" -eq 3 ]
  t [ "$(code_of bash "$alias_sh" on)" -eq 2 ]
  t [ "$(code_of bash "$alias_sh" nope)" -eq 2 ]
  bash "$alias_sh" off >/dev/null 2>&1
  t [ ! -e "$tmp/.kill-switch" ]
}
test_alias_warns_once_on_stderr() {
  err="$(bash "$alias_sh" status 2>&1 >/dev/null)"
  t [ "$(grep -c 'deprecated' <<<"$err")" -eq 1 ]
  t [ "$(wc -l <<<"$err" | tr -d ' ')" -eq 1 ]
  t grep -q 'Clear' <<<"$(bash "$alias_sh" status 2>/dev/null)"
}

test_check_clear_when_no_flag; test_on_creates_flag_with_reason; test_check_blocks_with_exit_3_and_reason
test_on_requires_reason; test_status_reports_active; test_off_removes_flag; test_off_when_clear_is_noop
test_unknown_command_fails; test_reason_newlines_flattened; test_legacy_flag_blocks_check
test_legacy_flag_blocks_even_without_reason; test_off_removes_both_flags
test_alias_forwards_args_and_codes; test_alias_warns_once_on_stderr
echo "kill-switch: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
