#!/usr/bin/env bash
# Tests for scripts/lint-skills.sh with fixture skills. Usage: bash tests/lint-skills.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
lint="$here/scripts/lint-skills.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
skill() { mkdir -p "$tmp/$1/$2"; printf '%s\n' "$3" > "$tmp/$1/$2/SKILL.md"; }
code_of() { set +e; bash "$lint" "$1" >/dev/null 2>&1; local c=$?; set -e; echo "$c"; }

ok_write=$'---\nname: a\nmetadata:\n  team: special-ops\n  linear: write\n---\nRun kill-switch.sh check. Follow ~/Builder/playbook/patterns/agent-comms.md.'
ok_read=$'---\nname: b\nmetadata:\n  team: special-ops\n  linear: read\n---\nRun kill-switch.sh check.'
other=$'---\nname: c\n---\nNot special ops; no rules apply.'

skill good a "$ok_write"; skill good b "$ok_read"; skill good c "$other"
t [ "$(code_of "$tmp/good")" -eq 0 ]

skill nocomms a "${ok_write/Follow ~\/Builder\/playbook\/patterns\/agent-comms.md./}"
t [ "$(code_of "$tmp/nocomms")" -eq 1 ]          # writes to Linear without the protocol

skill nolinear a $'---\nname: a\nmetadata:\n  team: special-ops\n---\nRun kill-switch.sh check.'
t [ "$(code_of "$tmp/nolinear")" -eq 1 ]         # must declare linear: read|write|none

skill badvalue a $'---\nname: a\nmetadata:\n  team: special-ops\n  linear: sometimes\n---\nRun kill-switch.sh check.'
t [ "$(code_of "$tmp/badvalue")" -eq 1 ]

sentinel_ok="$ok_write"$'\nTag every finding from ~/Builder/playbook/patterns/review-categories.md.'
skill sentinelok sentinel "$sentinel_ok"
t [ "$(code_of "$tmp/sentinelok")" -eq 0 ]
skill nocats sentinel "$ok_write"
t [ "$(code_of "$tmp/nocats")" -eq 1 ]           # Sentinel must tag findings from review-categories.md

skill oldkey a "${ok_write/  linear: write/  linear: write
  call-sign: a}"
t [ "$(code_of "$tmp/oldkey")" -eq 1 ]           # metadata key is agent-name:, not call-sign:
skill newkey a "${ok_write/  linear: write/  linear: write
  agent-name: a}"
t [ "$(code_of "$tmp/newkey")" -eq 0 ]

t [ "$(code_of "$tmp/missing")" -eq 2 ]          # no such directory
# The real skills pass.
t [ "$(code_of "$here/skills")" -eq 0 ]

echo "lint-skills: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
